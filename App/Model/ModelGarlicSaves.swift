import Foundation
import GarlicCore

/// The GarlicSaves account and the numbers GarlicSaves shows everybody.
extension Model {
    enum AccountState { case signedOut, checking, confirmed, refused, silent }

    var accountState: AccountState {
        if signIn == nil { return .signedOut }
        if signInRefused { return .refused }
        if garlicAccount != nil { return .confirmed }
        return checkingAccount ? .checking : .silent
    }

    /// GarlicSaves can be asked for something, as far as the app knows.
    var signedIn: Bool { signIn != nil && !signInRefused }

    /// What the settings say next to GarlicSaves.
    var garlicSavesSummary: String {
        switch accountState {
        case .signedOut: return "Not signed in"
        case .refused: return "Sign in again"
        case .checking, .confirmed, .silent: return hasPriority ? "Priority" : "Signed in"
        }
    }

    // MARK: Signing in

    func startSignIn() {
        guard !working, !signingIn else { return }
        signingIn = true
        signInProblem = nil
        signInTask = Task {
            defer {
                signInCode = nil
                signingIn = false
                signInTask = nil
            }
            do {
                // The old key has nothing to do with this.
                let visitor = GarlicSaves(), code = try await visitor.signInCode()
                signInCode = code
                let next = try await visitor.signIn(with: code)
                signInCode = nil
                use(next)
                // It counts right now either way. Only after the next start it would be gone.
                do { try SavedSignIn.keep(next) } catch {
                    signInProblem = "You are signed in, but only until you close the app. " + error.localizedDescription
                    log("GarlicSaves", error.localizedDescription)
                }
                log("GarlicSaves", "Signed in")
                signingIn = false
                await checkAccount(force: true)
            } catch {
                guard !Task.isCancelled else { return }
                signInProblem = error.localizedDescription
                log("GarlicSaves", error.localizedDescription)
            }
        }
    }

    func cancelSignIn() { signInTask?.cancel() }

    private func use(_ next: SignIn) {
        accountTask?.cancel()
        accountTask = nil
        signIn = next
        garlic = GarlicSaves(signIn: next)
        garlicAccount = nil
        accountDate = nil
        signInRefused = false
        checkingAccount = false
    }

    // MARK: The account

    /// Asks GarlicSaves who is signed in. Once a minute is enough.
    func checkAccount(force: Bool = false) async {
        guard let signIn, !signingIn else { return }
        if let accountTask { return await accountTask.value }
        if !force, let accountDate, abs(accountDate.timeIntervalSinceNow) < 60 { return }
        checkingAccount = true
        let garlic = garlic
        let task = Task {
            let answer: Result<GarlicAccount, any Error>
            do { answer = .success(try await garlic.account()) } catch { answer = .failure(error) }
            // Somebody signed in with another account in the meantime.
            guard !Task.isCancelled, self.signIn == signIn else { return }
            accountTask = nil
            checkingAccount = false
            accountDate = Date()
            switch answer {
            case .success(let account):
                garlicAccount = account
                signInRefused = false
                rememberPriority(account)
            case .failure(let error):
                garlicAccount = nil
                if GarlicSaves.isSignedOut(error), !signInRefused {
                    signInRefused = true
                    log("GarlicSaves", "The sign-in is not valid any more. Saves and jobs are kept.")
                }
            }
        }
        accountTask = task
        await task.value
    }

    /// - Returns: whether GarlicSaves still knows this sign-in, after it turned something away.
    func stillSignedIn(after error: any Error) async -> Bool {
        if GarlicSaves.isSignedOut(error) { await checkAccount(force: true) }
        return signedIn
    }

    // MARK: Priority

    var hasPriority: Bool {
        guard signedIn else { return false }
        if let garlicAccount, let accountDate, abs(accountDate.timeIntervalSinceNow) < 300 { return garlicAccount.hasPriority() }
        // When GarlicSaves cannot be asked, its last answer still counts.
        return rememberedPriority.map { $0.active(for: signIn?.installation ?? "") } ?? false
    }

    private static let priorityKey = "rememberedPriority"
    private var rememberedPriority: RememberedPriority? { UserDefaults.standard.data(forKey: Self.priorityKey).flatMap { try? JSONDecoder().decode(RememberedPriority.self, from: $0) } }
    private func rememberPriority(_ account: GarlicAccount) {
        UserDefaults.standard.set(RememberedPriority(account, account: signIn?.installation ?? "").flatMap { try? JSONEncoder().encode($0) }, forKey: Self.priorityKey)
    }

    // MARK: The queue

    /// Why nothing new can go to GarlicSaves. Nil when it can, or when nobody knows.
    var queueObstacle: String? { GarlicQueue.obstacle(numbers, priority: hasPriority) }

    /// Asks for new numbers, unless that was done a moment ago.
    func refreshNumbers(force: Bool = false, patience: TimeInterval = 10) async {
        if let numbersTask { return await numbersTask.value }
        if !force, let numbersDate, abs(numbersDate.timeIntervalSinceNow) < 10 { return }
        numbersDate = Date()
        askingNumbers = true
        let garlic = garlic
        let task = Task {
            let next = try? await garlic.numbers(patience: patience)
            if let next {
                numbers = next
                crowded = GarlicQueue.isCrowded(next, before: crowded)
            }
            numbersFailed = next == nil
            askingNumbers = false
            numbersTask = nil
        }
        numbersTask = task
        await task.value
    }

    /// Only the free queue can be full, so with Priority nobody has to look at it all the time.
    func watchNumbers() {
        numbersLoop?.cancel()
        guard foreground else { return }
        numbersLoop = Task { [weak self] in
            while !Task.isCancelled {
                if let self, signedIn, !hasPriority { await refreshNumbers() }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    /// Whether GarlicSaves can work out keys right now. A PS5 does not wait long, so it is better to know before it is asked.
    func checkGarlicSaves(_ say: @escaping (String) -> Void) async throws {
        try await garlic.checkSessionKeys()
        say("Checking the queue of GarlicSaves")
        let account = Task { await checkAccount() }
        if numbers?.isFresh(15) != true { await refreshNumbers(patience: 3) }
        await account.value
        try Task.checkCancellation()
        guard signedIn else { throw GarlicError.answered(401, "The sign-in is not valid any more.") }
        if let queueObstacle { throw GarlicError.told(queueObstacle) }
        let waiting = numbers?.waiting ?? 0
        switch GarlicQueue.load(numbers, priority: hasPriority) {
        case .fine: say("GarlicSaves has \(waiting) jobs waiting")
        case .busy: say("GarlicSaves is busy, with \(waiting) jobs waiting. The keys may come too late")
        case .tooMuch: throw GarlicError.told("GarlicSaves has \(waiting) jobs waiting, so the keys would come too late. Nothing was started. Try again when its queue is shorter.")
        case .nobody: throw GarlicError.told("No PS5 of GarlicSaves is working right now. Nothing was started. Try again later.")
        case nil:
            guard accountState == .confirmed else { throw GarlicError.told("GarlicSaves does not answer. Nothing was started. Try again in a few minutes.") }
            say("GarlicSaves did not say how busy it is")
        }
    }
}
