import Foundation
import Network
import UIKit
import GarlicCore

struct FinishedWork: Equatable {
    let id = UUID()
    let operation: GarlicCore.Operation
    let saves: Set<UUID>
}

extension GarlicCore.Operation {
    var topic: String {
        switch self {
        case .decrypt: return "Decrypt"
        case .encrypt: return "Encrypt"
        case .resign: return "Re-sign"
        }
    }
}

/// Decrypting, encrypting and re-signing. How it is done is in WorkRunner. This is
/// what the app has to do with it: starting, stopping, and showing how it goes.
extension Model: WorkHost {
    var items: [WorkItem] { line.items }

    // MARK: The line on the storage

    func openLine() {
        guard FileManager.default.fileExists(atPath: lineFile.path) else { return }
        do { line = WorkLine(try JSONDecoder().decode(WorkLine.self, from: Data(contentsOf: lineFile)).items) } catch {
            lineLost = true
            status = "The list of your saves could not be read. Nothing was deleted."
        }
    }

    func keep(_ next: WorkLine, anyway: Bool) throws {
        if anyway { line = next }
        guard !lineLost else { throw GarlicError.told("The list of your saves could not be read, so nothing can be added to it.") }
        try JSONEncoder().encode(next).write(to: lineFile, options: .atomic)
        // The app writes this in the background, too, while the iPad may be locked.
        try? FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: lineFile.path)
        line = next
    }

    func folder(of id: UUID) -> URL { workFolder.appendingPathComponent(id.uuidString, isDirectory: true) }
    func result(of item: WorkItem) -> URL? { item.output.map { folder(of: item.id).appendingPathComponent($0) } }
    func input(of item: WorkItem) -> URL { folder(of: item.id).appendingPathComponent(item.input) }

    func staging() throws -> URL {
        let place = stagingFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try Disk.makeFolder(place)
        return place
    }

    // MARK: What the runner asks

    func limits() async throws -> WorkLimits {
        if accountDate.map({ abs($0.timeIntervalSinceNow) >= 300 }) ?? true { await checkAccount() }
        if !hasPriority { await refreshNumbers() }
        try Task.checkCancellation()
        guard signedIn else { throw GarlicError.answered(401, "The sign-in is not valid any more.") }
        return WorkLimits(jobs: hasPriority ? 2 : 1, obstacle: queueObstacle)
    }

    /// The save from the PS5 an item is made from.
    func download(_ item: WorkItem) -> PS5File? { item.source.flatMap { source in downloads.first { $0.id == source } } }

    /// One transfer, one game and one user.
    func group(of item: WorkItem) -> String? { download(item).map { $0.folder } }
    func game(of item: WorkItem) -> String? { download(item)?.game }

    func tell(_ id: UUID, _ news: WorkNews) { workProgress.update(id, news) }
    func cameBack(_ id: UUID) { workProgress.check(id) }
    func tell(_ id: UUID, _ step: WorkStep, _ words: String) { workProgress.update(id, step, note: words, saves: line.companions(of: id).count) }
    func note(_ words: String, about id: UUID?) {
        let topic = running?.topic ?? "Work"
        // The reason stands below what happened.
        for start in ["A save was refused: ", "GarlicSaves could not process a save: "] where words.hasPrefix(start) {
            return log(topic, "GarlicSaves could not process a save", [about(id), String(words.dropFirst(start.count))].compactMap { $0 }.joined(separator: ", "), problem: true)
        }
        log(topic, words, about(id), problem: words.hasPrefix("The connection broke"))
    }
    /// "Trosky region, day 12, 498 MB"
    private func about(_ id: UUID?) -> String? {
        guard let id, let item = line[id] else { return nil }
        let others = line.companions(of: id).count - 1
        return workTitle(item) + ", " + size(workBytes(item)) + (others > 0 ? ", and \(others) more" : "")
    }
    func ended(_ id: UUID) { workProgress.remove(id) }
    func failed(_ error: any Error) async -> Bool {
        let known = await stillSignedIn(after: error)
        await refreshNumbers(force: true)
        return known
    }

    func finished(_ ids: Set<UUID>, folders: [UUID: URL]) async {
        let all = workRun?.items ?? [], done = items.filter { all.contains($0.id) && $0.isDone }.count
        workProgress.count(finished: done, total: max(1, all.count))
        for item in items where ids.contains(item.id) && item.passing != true { await shelve(item, folder: folders[item.id]) }
        await learnKeys(from: ids)
    }

    // MARK: Starting

    /// A button was pressed.
    func start(_ operation: GarlicCore.Operation) {
        attempts = 0
        launch { [self] in try await run(operation) }
    }

    /// Works through everything that waits for this. It has to be called inside `launch`.
    func run(_ operation: GarlicCore.Operation) async throws {
        // The PS5 only waits a short while for its keys, and copying needs the network, so it comes first.
        // While it waits for somebody to pick games it needs neither.
        if consoleBusy { return waitForPS5(operation) }
        let batch = line.pending(operation)
        guard !batch.isEmpty else { return }
        // What comes back is about as big, and a decrypted save is there as a folder, too.
        let bytes = batch.reduce(Int64(0)) { $0 + workBytes($1) }
        if let trouble = roomProblem(operation == .decrypt ? bytes * 2 : bytes) {
            problemOperation = operation
            problem = PlainProblem(title: "Not enough free space", advice: trouble, canRetry: true, technical: trouble)
            throw GarlicError.told(trouble)
        }
        stopWatchingNetwork()
        finishedWork = nil
        problem = nil
        problemOperation = operation
        interrupted = nil
        // For an upload, the window shows everything that belongs to it.
        let all = together.isEmpty ? batch.map(\.id) : together + batch.map(\.id).filter { !together.contains($0) }
        workRun = WorkRun(operation: operation, items: all)
        running = operation
        defer {
            running = nil
            try? FileManager.default.removeItem(at: stagingFolder)
        }
        workProgress.begin(.init(operation), subject: subject(batch), total: all.count)
        if all.count > batch.count { workProgress.count(finished: items.filter { all.contains($0.id) && $0.isDone }.count, total: all.count) }

        func finished() -> Int {
            let ids = Set(batch.map(\.id)), done = Set(items.filter { ids.contains($0.id) && $0.isDone }.map(\.id))
            // The upload goes on by itself, and nobody sees the copies that were made for it.
            if !done.isEmpty, !isForUpload(workRun) { finishedWork = FinishedWork(operation: operation, saves: done) }
            return done.count
        }
        do {
            guard signIn != nil else { throw GarlicError.told("Sign in to GarlicSaves first.") }
            await checkAccount(force: true)
            try Task.checkCancellation()
            try await WorkRunner(garlic, operation, host: self).run()
            attempts = 0
            let count = finished()
            refreshLibrary()
            status = "Ready"
            if count > 0 { notify("\(operation.topic) finished", count == 1 ? "1 save is ready." : "\(count) saves are ready.") }
        } catch {
            _ = finished()
            refreshLibrary()
            goOnLater(operation, error)
            if error is CancellationError || timeRanOut {
                if timeRanOut { notify("Your saves are not finished", "Open GarlicTransfer to continue.") }
                throw CancellationError()
            }
            problem = PlainProblem.explain(error)
            notify("Something needs your attention", "Open GarlicTransfer to see what happened.")
            throw error
        }
    }

    /// The game, when all of it is about one, for the line at the bottom and the system's own window.
    private func subject(_ batch: [WorkItem]) -> String {
        guard !UserDefaults.standard.bool(forKey: "privacyMode") else { return "" }
        let games = Set(batch.map { gameID(of: $0.id) ?? "" })
        return games.count == 1 ? games.first.flatMap { $0.isEmpty ? nil : GameTitles.name($0) } ?? "" : ""
    }

    /// What a save says in a list while nothing about it moves.
    func words(for item: WorkItem) -> String {
        switch item.state {
        case .waiting: return "In the queue"
        case .sending: return running == item.operation ? "Uploading to GarlicSaves" : "GarlicSaves may already have it. Check your dashboard there before you upload it again"
        case .accepted: return running == item.operation ? "GarlicSaves has it" : "GarlicSaves has it. Resume to download it"
        case .lost: return "GarlicSaves no longer has it"
        case .failed: return "GarlicSaves could not process it"
        case .done: return "Done"
        }
    }

    // MARK: Going on

    var canRetryProblem: Bool { problemOperation != nil }
    func dismissProblem() { problem = nil }
    func dismissFinishedWork() { finishedWork = nil }
    func retryProblem() {
        guard let problemOperation, !busy else { return }
        problem = nil
        start(problemOperation)
    }

    /// Notes that work was stopped by iPadOS or by the network, not by the person.
    private func goOnLater(_ operation: GarlicCore.Operation, _ error: any Error) {
        guard let reason = AutoResume.reason(for: error, expired: timeRanOut) else { return }
        interrupted = operation
        guard reason == .connectionLost else { return }
        if network == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let online = path.status == .satisfied
                Task { @MainActor in self?.connection(online) }
            }
            monitor.start(queue: .global(qos: .utility))
            network = monitor
        }
        // The iPad may never have been offline. Each try waits longer.
        let seconds = [20, 60, 180][min(attempts, 2)]
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            carryOn()
        }
    }

    /// Only needed while a dropped connection has not come back.
    private func stopWatchingNetwork() {
        network?.cancel()
        network = nil
    }
    private func connection(_ online: Bool) {
        defer { wasOffline = !online }
        guard online, wasOffline else { return }
        stopWatchingNetwork()
        Task {
            // A new connection needs a moment before it carries data.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            carryOn()
        }
    }

    /// Goes on with what was interrupted. Never with what somebody stopped, and never past
    /// a save nobody knows the fate of.
    func carryOn() {
        guard switches.carryOn, foreground, !busy, !consoleBusy, signedIn, let operation = interrupted else { return }
        let open = line.pending(operation).filter(\.isOpen)
        guard AutoResume.allowed(attempts: attempts, waiting: open.count, unconfirmed: open.filter { $0.state == .sending }.count) else { return }
        interrupted = nil
        attempts += 1
        log("Work", "Continuing, try \(attempts) of \(AutoResume.limit)")
        launch { [self] in try await run(operation) }
    }

    // MARK: Taking out of the line

    func canSendAgain(_ item: WorkItem) -> Bool { !busy && line.companions(of: item).contains { line.canSendAgain($0, active: busy) } }

    /// Only somebody who looked at GarlicSaves, or saw it fail, can decide this.
    func sendAgain(_ id: UUID) {
        guard !busy, let item = line[id], canSendAgain(item) else { return }
        var next = line
        next.sendAgain(id)
        do { try keep(next, anyway: false) } catch { status = error.localizedDescription; return }
        problem = nil
        if signedIn { start(item.operation) }
    }

    func canTakeOut(_ item: WorkItem) -> Bool { !lineLost && line.canRemove(item) && (!busy || running == item.operation) }

    /// Takes saves out of the line. What they were made from stays. If they are being
    /// worked on, that stops first, and the others go on.
    func takeOut(_ ids: Set<UUID>) async {
        let all = ids.reduce(into: Set<UUID>()) { $0.formUnion(line.companions(of: $1)) }
        // Saves that only wait can go while another one runs. Not while one is being packed, because they may be in it.
        if busy, running != nil, !workProgress.isPreparing, items.filter({ all.contains($0.id) }).allSatisfy({ $0.state == .waiting && workProgress.step($0.id) == nil }) { return remove(all) }
        let resume = running
        if resume != nil {
            task?.cancel()
            await task?.value
        }
        guard !busy else { return }
        remove(all)
        if let resume, line.pending(resume).contains(where: { $0.state == .waiting || $0.state == .accepted }) { start(resume) }
    }
    private func remove(_ all: Set<UUID>) {
        guard !lineLost, items.filter({ all.contains($0.id) }).allSatisfy(line.canRemove) else { return }
        var next = line
        let gone = next.remove(all)
        guard !gone.isEmpty else { return }
        do { try keep(next, anyway: false) } catch { status = error.localizedDescription; return }
        for item in gone { try? FileManager.default.removeItem(at: folder(of: item.id)) }
        log("Work", gone.count == 1 ? "A save was removed from the queue." : "\(gone.count) saves were removed from the queue.")
        if let run = workRun, busy {
            let left = run.items.filter { !all.contains($0) }
            workRun = WorkRun(operation: run.operation, items: left)
            workProgress.count(finished: items.filter { left.contains($0.id) && $0.isDone }.count, total: max(1, left.count))
        }
    }

    /// Ends the work and takes what is not done out of the line. No save is deleted.
    func stop(_ operation: GarlicCore.Operation) {
        waitingForPS5.removeAll { $0 == operation }
        // An upload may wait for several kinds of job.
        let current = task, made = Set(workRun?.items ?? []), upload = isForUpload(workRun)
        current?.cancel()
        Task {
            await current?.value
            guard !busy else { return }
            interrupted = nil
            let more = upload ? items.filter { $0.passing == true || made.contains($0.id) } : []
            await takeOut(Set((line.pending(operation) + more).filter { $0.isOpen && line.canRemove($0) }.map(\.id)))
        }
    }
}
