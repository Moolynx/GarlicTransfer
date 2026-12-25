import SwiftUI
import GarlicCore

/// Sending one version of a game to the PS5: choosing it, getting it ready, the
/// steps at the PS5, and how far it is.
@MainActor struct UploadWindow: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    let gameID: String
    /// Known already when the upload was started from one group of saves.
    var firstVersion: String?
    /// Encrypts these, and asks who they are for when nobody knows.
    let encrypt: (Set<UUID>) -> Void
    /// Closed while the saves were still being made ready, so the app has to come back.
    let hidWhilePreparing: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: String?
    /// The saves that go as the PS5 made them, although they were edited here.
    @State private var back: Set<String> = []
    /// The game of saves that do not say it themselves.
    @State private var chosenGame: String?
    @State private var choosingGame = false
    @State private var moreCopies = false
    /// The list of versions was opened again after one was picked.
    @State private var changing = false
    /// The button was pressed, and edited saves are being encrypted.
    @State private var preparing = false
    @State private var lookingAtPS5 = false
    @State private var narrow = false
    @State private var check: AccountCheck?
    @State private var looks = 0

    private struct AccountKey: Equatable {
        let host: String
        let account: String
        let looks: Int
    }
    /// Whether the PS5 has the user the saves belong to.
    private struct AccountCheck {
        let key: AccountKey
        let problem: String?
    }

    // MARK: What goes

    private var game: GameEntries? { model.gameEntries().first { $0.id == gameID } }
    private func version(_ game: GameEntries) -> GameVersion? {
        if game.versions.count == 1 { return game.versions[0] }
        let key = picked ?? firstVersion
        return game.versions.first { $0.id == key }
    }
    private var plan: SendSet? {
        guard let game, let version = version(game) else { return nil }
        return model.sendSet(game, version, back: back)
    }
    private func title(_ set: SendSet) -> String? { set.title ?? chosenGame }

    // MARK: What is still missing

    private func accountKey(_ set: SendSet?) -> AccountKey? {
        guard let set, model.isPaired, model.knowsPS5, let host = model.selectedConsole?.host,
              set.accounts.count == 1, let account = set.accounts.first, AccountID.belongsToSomebody(account) else { return nil }
        return AccountKey(host: host, account: account, looks: looks)
    }
    private func checking(_ key: AccountKey?) -> Bool { key != nil && check?.key != key }
    private func accountProblem(_ key: AccountKey?) -> String? { check.flatMap { $0.key == key ? $0.problem : nil } }

    private func checkAccount(_ key: AccountKey?) async {
        guard let key else { check = nil; return }
        let problem: String?
        switch await model.users(with: key.account, on: key.host) {
        case 1: problem = nil
        case 0: problem = "These saves are for a user the app hasn't seen on your PS5. Let it look at your PS5 again."
        case nil: problem = "The app couldn't check the users of your PS5. Let it look at your PS5 again."
        default: problem = "Two users of your PS5 have this account. The app can't tell which one is meant."
        }
        guard !Task.isCancelled else { return }
        check = AccountCheck(key: key, problem: problem)
    }
    /// The PS5 has to be seen once, for its users and what it knows about its games.
    private func mustLook(_ key: AccountKey?) -> Bool {
        model.isPaired && model.canDownload && model.queueObstacle == nil && (!model.knowsPS5 || accountProblem(key) != nil)
    }
    /// The first thing in the way, in words.
    private func reason(_ set: SendSet, _ key: AccountKey?) -> String? {
        if model.searching { return "Looking for your PS5…" }
        guard let host = model.selectedConsole?.host else { return "Your PS5 was not found on your network." }
        if !model.isPaired { return "Pair your PS5 first." }
        if !model.signedIn { return "Sign in to GarlicSaves first." }
        if let obstacle = model.queueObstacle { return obstacle }
        if model.working { return "Wait until the other work is done." }
        if set.parts.contains(where: { $0.file.map { $0.console != host } ?? false }) {
            return "These saves came from another PS5. They can only go back to that one."
        }
        if title(set) == nil { return "Choose the game these saves are for." }
        if !model.knowsPS5 { return "The app has to look at your PS5 once before it can send saves." }
        return accountProblem(key)
    }

    // MARK: Going on

    private func go(_ set: SendSet) {
        model.dismissProblem()
        guard !set.toEncrypt.isEmpty else {
            if let title = title(set) { model.startUpload(set, title: title) }
            return
        }
        preparing = true
        encrypt(set.toEncrypt)
        Task {
            // If the work could not even start, do not wait for it.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if preparing, !model.busy { await afterEncrypting() }
        }
    }
    /// Goes on by itself once every save is ready. If one failed, nothing is sent.
    private func afterEncrypting() async {
        guard preparing, !model.busy else { return }
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard preparing, !model.busy else { return }
        for _ in 0..<80 {
            guard let set = plan, set.toEncrypt.isEmpty, model.problem == nil else { break }
            let key = accountKey(set)
            if !checking(key) {
                if reason(set, key) == nil { preparing = false; go(set); return }
                break
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard preparing, !Task.isCancelled else { return }
        }
        preparing = false
    }

    // MARK: Parts of the page

    private var line: some View { Rectangle().fill(look.line).frame(height: 1) }
    private func heading(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.footnote.weight(.medium)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
    private func head(_ name: String, _ id: String, _ detail: Text) -> some View {
        HStack(spacing: 18) {
            CoverPicture(titleID: id, accent: look.accent, enabled: look.covers, width: 62, height: 78, corner: 8, picture: model.library.pictures[id])
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: name).font(.body.weight(.medium)).lineLimit(2)
                detail.font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
    private func amount(_ set: SendSet) -> Text {
        let count = set.parts.count
        return (count == 1 ? Text("1 save") : Text("\(count) saves")) + Text(verbatim: ", " + model.size(set.bytes))
    }

    // MARK: Which version

    private func choice(_ version: GameVersion, _ game: GameEntries, on: Bool) -> some View {
        Button {
            if !on { picked = version.id; back = [] }
            changing = false
        } label: {
            HStack(spacing: 14) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 21)).foregroundStyle(on ? Color.primary : Color.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: model.moment(version.date)).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    Text(verbatim: model.words(version, user: game.shared)).font(.footnote).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 16).frame(minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).disabled(preparing || model.working).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func card(_ versions: [GameVersion], _ game: GameEntries, _ chosen: GameVersion?) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(versions.enumerated()), id: \.element.id) { index, item in
                choice(item, game, on: item.id == chosen?.id).overlay(alignment: .top) { if index > 0 { line.padding(.leading, 51) } }
            }
        }.background(RoundedRectangle(cornerRadius: 16).fill(look.soft.opacity(0.6))).clipShape(RoundedRectangle(cornerRadius: 16))
    }
    /// The version that was picked. The others make room for its saves.
    private func pickedVersion(_ version: GameVersion, _ game: GameEntries) -> some View {
        Button { changing = true } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: model.moment(version.date)).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    Text(verbatim: model.words(version, user: game.shared)).font(.footnote).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength: 0)
                Text("Change").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
            }.padding(.horizontal, 16).frame(minHeight: 60).background(RoundedRectangle(cornerRadius: 16).fill(look.soft.opacity(0.6))).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).disabled(preparing || model.working).accessibilityHint(Text("Shows all versions")).padding(.bottom, 20)
    }
    @ViewBuilder private func versions(_ game: GameEntries, _ chosen: GameVersion?) -> some View {
        let earlier = game.earlier
        // A long list starts with the newest ones, and the one that was chosen.
        let shown = moreCopies || earlier.count <= 4 ? earlier : earlier.enumerated().filter { $0.offset < 3 || $0.element.id == chosen?.id }.map(\.element)
        VStack(alignment: .leading, spacing: 10) {
            Text("Which version?").font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if !game.current.isEmpty {
                heading("Current Copies")
                card(game.current, game, chosen)
            }
            if !shown.isEmpty {
                heading("Earlier Copies").padding(.top, 6)
                card(shown, game, chosen)
            }
            if shown.count < earlier.count { PillButton(title: "Show All \(earlier.count) Earlier Copies", look: look, style: .plain) { moreCopies = true } }
        }.padding(.bottom, 20)
    }

    // MARK: Which saves

    private func state(_ part: SendSet.Part) -> LocalizedStringKey {
        switch part.state {
        case .edited: return part.entry.edited == nil ? "Gets encrypted first" : "Edited, your changes go"
        case .ready: return "Encrypted, ready to go"
        case .sent: return "Sent before, goes again"
        case .untouched: return part.back ? "Goes as your PS5 made it" : "Not changed, goes as it was"
        }
    }
    private func half(_ name: LocalizedStringKey, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.footnote.weight(.medium)).lineLimit(1).foregroundStyle(on ? Color.primary : Color.secondary)
                .padding(.horizontal, 12).frame(minWidth: 76, minHeight: 36).background { if on { RoundedRectangle(cornerRadius: 9).fill(look.soft) } }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func which(_ part: SendSet.Part) -> some View {
        HStack(spacing: 0) {
            half("Edited", !part.back) { back.remove(part.id) }
            half("Original", part.back) { back.insert(part.id) }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 12).fill(look.ground.opacity(0.6))).fixedSize().disabled(preparing || model.working)
        .accessibilityElement(children: .contain).accessibilityLabel(Text(verbatim: part.entry.title))
    }
    private func row(_ part: SendSet.Part) -> some View {
        RoomStack(narrow: narrow && part.choice, below: 8, beside: 14) {
            HStack(spacing: 14) {
                Image(systemName: part.entry.editable == nil || part.back ? "lock" : "lock.open").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(part.entry.editable == nil || part.back ? Color.secondary : Color.primary).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: part.entry.title).font(.subheadline).lineLimit(1).truncationMode(.middle)
                    Text(state(part)).font(.footnote).foregroundStyle(part.state.waiting ? look.accent : Color.secondary)
                }
                Spacer(minLength: 0)
            }
            if part.choice { which(part).padding(.leading, narrow ? 34 : 0) }
            else { Text(verbatim: model.size(part.bytes)).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
        }.padding(.vertical, 8).frame(minHeight: 60)
    }
    private func setting(_ name: LocalizedStringKey, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(name)
            Spacer(minLength: 12)
            Text(verbatim: value).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }.font(.subheadline).frame(minHeight: 56)
    }
    /// The PS5 user by name, or else the account by the name it has in the settings.
    private func user(_ set: SendSet) -> String {
        if privacyMode { return "Hidden" }
        if !set.version.user.isEmpty { return set.version.user }
        let account = set.accounts.first ?? ""
        return model.accounts.accounts.first { $0.accountID.lowercased() == account }?.name ?? (account.isEmpty ? "Not chosen yet" : account)
    }
    @ViewBuilder private func saves(_ set: SendSet) -> some View {
        heading("These go together").padding(.bottom, 8)
        line
        ForEach(set.parts) { part in
            row(part)
            line
        }
        setting("For", user(set))
        line
        if set.title == nil {
            Button { choosingGame = true } label: {
                HStack(spacing: 8) {
                    Text("Game").foregroundStyle(Color.primary)
                    Spacer(minLength: 12)
                    Text(verbatim: chosenGame.map { GameTitles.name($0) + ", " + $0 } ?? "Choose").foregroundStyle(chosenGame == nil ? look.accent : Color.secondary).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }.font(.subheadline).frame(minHeight: 56).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(model.working)
            line
        }
    }
    @ViewBuilder private func notes(_ set: SendSet, _ game: GameEntries, _ key: AccountKey?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if set.tooBig {
                WindowNote(text: Text("These saves are more than 4 GB together. The PS5 can't take them in one go, and sending only some could remove the others. Nothing is sent."), look: look)
            }
            if set.version.source == .console, !set.version.latest {
                WindowNote(text: Text("This is an earlier copy. The whole game goes back to how it was then."), look: look)
            }
            if set.version.source != .console {
                WindowNote(text: Text("Only \(set.parts.count == 1 ? "this save goes" : "these saves go"). Your PS5 may remove the other saves of this game, so keep your copies."), look: look)
            }
            if !game.versions.contains(where: { $0.source == .console }) {
                WindowNote(text: Text("There is no copy of your own saves of this game here. Get them from your PS5 first, so you can go back."), look: look)
            }
            if !preparing {
                if model.porchNews == .chosen, reason(set, key) == nil { WindowNote(text: Text("Your PS5 is waiting for these saves. Press Upload to PS5."), look: look) }
                if let reason = reason(set, key), !set.tooBig { Text(LocalizedStringKey(reason)).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                if model.transferProblem != nil || model.transferStopped {
                    TransferTrouble(model: model, look: look)
                    TransferDetails(model: model, look: look)
                } else if let problem = model.problem {
                    WindowNote(text: Text(verbatim: problem.title), look: look)
                }
            }
        }.padding(.top, 16)
    }
    private func footer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 14) { content() }.frame(maxWidth: .infinity).padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 20)
    }
    private func small(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
    @ViewBuilder private func button(_ set: SendSet?, _ key: AccountKey?) -> some View {
        if let set, !changing {
            let waiting = checking(key)
            if mustLook(key), !preparing {
                PillButton(title: "Look at My PS5", look: look, style: .filled, height: 50, wide: true) { model.dismissTransfer(); lookingAtPS5 = true }
            } else {
                PillButton(title: "Upload to PS5", look: look, style: .filled, height: 50, wide: true) { go(set) }
                    .disabled(preparing || waiting || set.tooBig || set.parts.isEmpty || reason(set, key) != nil)
            }
            if waiting { HStack(spacing: 10) { ProgressView().controlSize(.small); small("Checking your PS5…") } } else { small("Nothing is sent until every save is ready.") }
        } else {
            PillButton(title: "Upload to PS5", look: look, style: .filled, height: 50, wide: true) {}.disabled(true)
            small("Pick a version first.")
        }
    }
    @ViewBuilder private var review: some View {
        if let game {
            let set = plan, key = accountKey(set)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        head(game.name, game.id, set.map { amount($0) } ?? Text("\(game.versions.count) versions on this iPad")).padding(.bottom, 20)
                        if game.versions.count > 1 {
                            if let version = set?.version, !changing { pickedVersion(version, game) } else { versions(game, set?.version) }
                        }
                        if let set, !changing {
                            saves(set)
                            notes(set, game, key)
                        }
                    }.padding(.horizontal, 26).padding(.vertical, 8)
                }
                footer { button(set, key) }
            }
        } else { Text("These saves are not on this iPad any more.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }

    // MARK: On the way

    /// The PS5 finds this iPad while the saves are still being made ready.
    private var early: Text {
        if model.porchNews == .chosen { return Text("Your PS5 chose this iPad already. It goes on when your saves are ready. If it gives up before that, choose this iPad there once more.") }
        return Text("Your PS5 can find this iPad already. Choose it there when this window says that your saves are ready.")
    }

    private func step(_ number: Int, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(number, format: .number).font(.footnote.weight(.medium)).frame(width: 28, height: 28).background(Circle().fill(look.soft))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 4)
            Spacer(minLength: 0)
        }.padding(.vertical, 14).overlay(alignment: .top) { line }
    }
    /// Reading and checking, just before the steps.
    private var checkingSaves: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) { ProgressView().controlSize(.small); Text("Checking your saves").font(.callout) }
                early.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("Nothing is sent until every save is ready.").font(.footnote).foregroundStyle(.secondary)
            }.padding(.horizontal, 26).padding(.vertical, 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            TransferFooter(model: model, look: look) { dismiss() }
        }
    }
    private var owner: String {
        let user = model.sendSubject?.user ?? ""
        return privacyMode || user.isEmpty ? "their owner" : user
    }
    /// Everything is checked. Now somebody has to go to the PS5.
    private var steps: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Your saves are checked and waiting on this iPad.").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 16)
                    step(1, "Sign in on the PS5 as \(owner)", "The saves belong to this user. For anybody else the PS5 does not take them.")
                    step(2, "Delete this game's saves on the PS5", "Settings, Saved Data and Game/App Settings, Saved Data (PS5), Upload or Delete from Console Storage. If they stay, the PS5 says that there is nothing to transfer. Your untouched copies are safe on this iPad.")
                    step(3, "Open Data Transfer", "Settings, System, System Software, Data Transfer")
                    step(4, "Choose \(PS5Transfers.uploadName)", "When the PS5 asks for the power button of the other PS5, just wait. This iPad presses it for you. If it asks what to transfer, leave only Saved Data ticked.")
                    line
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text(verbatim: model.shown(model.transferStep, privacy: privacyMode)).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(minHeight: 52)
                    line
                    TransferDetails(model: model, look: look)
                }.padding(.horizontal, 26).padding(.vertical, 8)
            }
            TransferFooter(model: model, look: look) { dismiss() }
        }
    }
    private var sending: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CounterMeter(counter: model.transferCounter, look: look).padding(.top, 4).padding(.bottom, 16)
                    if let subject = model.sendSubject { SendingGame(counter: model.transferCounter, subject: subject, picture: model.library.pictures[subject.titleID], look: look) }
                    line
                    TransferDetails(model: model, look: look)
                    Text("Keep this iPad on and near your router. You can hide this window.").font(.footnote).foregroundStyle(.secondary)
                }.padding(.horizontal, 26)
            }
            TransferFooter(model: model, look: look) { dismiss() }
        }
    }
    private var sent: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Image(systemName: "checkmark").font(.system(size: 30, weight: .medium)).foregroundStyle(.green).accessibilityHidden(true)
                Text("Sent to your PS5").font(.title3.weight(.semibold))
                Text("Load the save in the game before you delete anything here.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(.horizontal, 40).frame(maxHeight: .infinity)
            footer { PillButton(title: "Done", look: look, style: .filled, height: 50, wide: true) { model.dismissTransfer(); dismiss() } }
        }
    }

    // MARK: The window

    private enum Page { case review, game, getting, checking, steps, sending, sent }
    private var page: Page {
        if model.uploading {
            switch model.sendPhase {
            case .idle, .preparing: return .checking
            case .ready: return .steps
            case .sending, .sent: return .sending
            }
        }
        if model.sendPhase == .sent { return .sent }
        if preparing, model.busy { return .getting }
        return choosingGame ? .game : .review
    }
    private var title: LocalizedStringKey {
        switch page {
        case .review: return "Send to Your PS5"
        case .game: return "Choose the Game"
        case .getting, .checking: return "Getting Your Saves Ready"
        case .steps: return "Ready, Now Your PS5"
        case .sending: return "Uploading to Your PS5"
        case .sent: return "All Done"
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: title, close: { dismiss() }) {
                if page == .game { PillButton(title: "Back", look: look, style: .plain) { choosingGame = false } }
            }
            switch page {
            case .review: review
            case .game: GameChoice(model: model, look: look) { id in chosenGame = id; choosingGame = false }
            case .getting: WorkPage(model: model, work: model.workProgress, look: look, hide: { dismiss() }, note: early)
            case .checking: checkingSaves
            case .steps: steps
            case .sending: sending
            case .sent: sent
            }
        }
        .background(look.raised.ignoresSafeArea())
        .onGeometryChange(for: Bool.self) { space in space.size.width < 480 } action: { value in narrow = value }
        .sheet(isPresented: $lookingAtPS5, onDismiss: { looks += 1 }) { GetWindow(model: model, library: model.library, look: look) { lookingAtPS5 = false } }
        .task { await model.refreshNumbers() }
        .task(id: accountKey(plan)) { await checkAccount(accountKey(plan)) }
        .task(id: model.busy) { await afterEncrypting() }
        .onAppear { model.wantsPorch = true }
        .onChange(of: model.selectedConsole?.host) { _, _ in model.tendPorch() }
        .onDisappear {
            let goesOn = preparing && model.busy
            if goesOn { hidWhilePreparing() } else { model.wantsPorch = false }
        }
        .modifier(WindowSize(wide: false))
    }
}

/// The game that is on its way, and how many of its saves are across.
private struct SendingGame: View {
    @ObservedObject var counter: TransferCounter
    let subject: SendSubject
    let picture: URL?
    let look: PadLook

    var body: some View {
        let count = subject.sizes.count, sent = subject.sent(counter.now?.done ?? 0)
        HStack(spacing: 14) {
            CoverPicture(titleID: subject.titleID, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: 6, picture: picture)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: GameTitles.name(subject.titleID)).font(.callout.weight(.medium)).lineLimit(1)
                (count == 1 ? Text("1 save") : Text("\(count) saves, \(sent) of \(count) sent")).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
        }.frame(minHeight: 60).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }
}

/// Encrypted files from outside do not say which game they are for. The user picks
/// one of the games on the PS5, or types its ID.
private struct GameChoice: View {
    @ObservedObject var model: Model
    let look: PadLook
    let choose: (String) -> Void
    @State private var search = ""
    @FocusState private var searching: Bool

    private var games: [String] {
        let ids = Array(Set(model.gamesOnPS5 + model.gamesHere)).filter { GameID.isPS5($0) }
        let found = ids.filter { WordSearch.finds(search, in: [GameTitles.name($0), $0]) }
        return found.sorted { (a: String, b: String) -> Bool in
            let order = GameTitles.name(a).localizedStandardCompare(GameTitles.name(b))
            return order == .orderedSame ? a < b : order == .orderedAscending
        }
    }
    /// Any other game can be typed.
    private var typed: String? {
        let id = search.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return GameID.isPS5(id) && !games.contains(id) ? id : nil
    }
    private func row(_ id: String) -> some View {
        Button { choose(id) } label: {
            HStack(spacing: 14) {
                CoverPicture(titleID: id, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: 6, picture: model.library.pictures[id])
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: GameTitles.name(id)).font(.callout.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                    GameBadge(id: id).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.frame(minHeight: 62).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }

    var body: some View {
        let games = games, typed = typed
        VStack(alignment: .leading, spacing: 12) {
            Text("The app can't look inside these saves. Pick the game and version they were made with.").font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SearchField(text: $search, focus: $searching, look: PadLook(ground: look.ground, raised: look.soft, accent: look.accent, button: look.button, onButton: look.onButton, covers: look.covers))
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let typed { row(typed) }
                    ForEach(games, id: \.self) { row($0) }
                    if games.isEmpty, typed == nil {
                        Text("Type the ID of the game, such as PPSA12345.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                    }
                }.padding(.bottom, 20)
            }
        }.padding(.horizontal, 26)
    }
}
