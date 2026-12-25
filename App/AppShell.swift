import SwiftUI
import GarlicCore

@main struct GarlicTransferApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        WindowGroup {
            AppShell(model: model, library: model.library).modifier(OwnTextSize()).preferredColorScheme(model.looks.mode.scheme)
        }
    }
}

/// The text size of the settings, on top of the one of iPadOS.
private struct OwnTextSize: ViewModifier {
    @AppStorage("ipadTextScale") private var offset = 0.0
    @Environment(\.dynamicTypeSize) private var system

    func body(content: Content) -> some View {
        let sizes = DynamicTypeSize.allCases, base = sizes.firstIndex(of: system) ?? 3
        content.dynamicTypeSize(sizes[max(0, min(sizes.count - 1, base + Int(offset.rounded())))])
    }
}

/// The windows that open over the pages. There is one at a time; the next one waits
/// until the last one is gone.
private enum AppWindow: Identifiable {
    case get, region, work
    /// One game, and one copy of it when that is known.
    case send
    case account(HandoffDraft)
    /// Whose account the files belong to that are picked next.
    case resignFiles, encryptedFiles
    case facts(SaveEntry), backups(SaveEntry)
    case pickFiles, pickToResign(String), pickEncrypted(String)
    case replace(UUID, SaveFile)

    var id: String {
        switch self {
        case .get: return "get"
        case .send: return "send"
        case .region: return "region"
        case .work: return "work"
        case .account(let draft): return "account" + draft.id.uuidString
        case .resignFiles: return "resign"
        case .encryptedFiles: return "encrypted"
        case .facts(let entry): return "facts" + entry.id.uuidString
        case .backups(let entry): return "backups" + entry.id.uuidString
        case .pickFiles: return "pick"
        case .pickToResign: return "pick to resign"
        case .pickEncrypted: return "pick encrypted"
        case .replace(let copy, let file): return copy.uuidString + file.path
        }
    }
}

/// The app: its pages, its windows, and what happens after one job is done.
@MainActor private struct AppShell: View {
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    @AppStorage("downloadGameCovers") private var covers = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @StateObject private var swap = SwapStore()
    @State private var page = PadPage.games
    @State private var settingsPage = SettingsPage.appearance
    @State private var settingsPath: [SettingsPage] = []
    /// Another page led to one page of the settings, so a narrow window starts with it.
    @State private var settingsDirect = false
    @State private var window: AppWindow?
    @State private var nextWindow: AppWindow?
    /// The next window was not asked for by a tap, but because the PS5 needs somebody.
    @State private var nextCalled = false
    @State private var editing: EditorRequest?
    @State private var question: DeleteQuestion?
    /// The dashboard is not a window of its own. It hangs below its button.
    @State private var dashboard = false

    // MARK: Colours

    private var look: PadLook { model.looks.colours(scheme, covers: covers) }
    private var style: LibraryStyle { LibraryStyle(accent: look.accent, button: look.button, surface: look.raised, background: look.ground, covers: covers) }

    // MARK: Windows

    /// Something else is in front that the next window has to wait for.
    private var covered: Bool {
        window != nil || dashboard || editing != nil || question != nil || library.request != nil || model.saveExport != nil || model.fileNotice != nil
    }
    private func open(_ next: AppWindow) {
        guard covered else { window = next; return }
        nextCalled = false
        nextWindow = next
        window = nil
        dashboard = false
        openWaiting()
    }
    /// The last window needs a moment to go. The system drops a window that comes too early.
    private func openWaiting() {
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            closed()
        }
    }
    private func closed() {
        // The upload window forgets its game only when nothing is on its way.
        if window == nil, !model.working, model.transferProblem == nil, !comeBack, nextWindow == nil { sendGame = nil; sendVersion = nil }
        guard !covered, let next = nextWindow else { return }
        nextWindow = nil
        // By now the PS5 may be done without help.
        if !nextCalled || model.transferring || model.transferProblem != nil { window = next }
    }
    /// A transfer needs somebody. Other windows are finished first, the editor always.
    private func called() {
        let next = lastKind == .send ? AppWindow.send : lastKind == .get ? .get : nil
        if lastKind == .pair { if !covered { openSettings(.console) }; return }
        guard let next, window?.id != next.id else { return }
        // The upload window has a window of its own for looking at the PS5.
        if case .send = window, lastKind == .get { return }
        guard covered else { window = next; return }
        nextCalled = true
        nextWindow = next
        dashboard = false
    }
    @State private var lastKind: TransferKind?
    private func showTransfer() {
        if model.transferKind == .pair || (model.transferProblem != nil && lastKind == .pair) { openSettings(.console) } else { open(lastKind == .send ? .send : .get) }
    }

    // MARK: One job after the other

    private enum Job { case encrypt(Set<UUID>, String), decrypt(Set<UUID>) }
    /// What still has to run for the saves that were ticked.
    @State private var jobs: [Job] = []
    /// Open the upload window with these once every save is ready.
    @State private var uploadAfter = false
    @State private var uploadReady: Set<UUID> = []
    /// The upload window was hidden while its saves were being encrypted.
    @State private var comeBack = false
    @State private var sendGame: String?
    @State private var sendVersion: String?

    /// Encrypts for the account each save came from, then decrypts the others.
    private func carryOut(decrypt: Set<UUID>, encrypt: Set<UUID>) {
        guard model.canDecrypt else { return }
        var accounts: [String: Set<UUID>] = [:], unknown = Set<UUID>()
        for id in encrypt {
            if let account = model.originalAccount(of: [id]) { accounts[account, default: []].insert(id) } else { unknown.insert(id) }
        }
        jobs = accounts.keys.sorted().map { (account: String) -> Job in .encrypt(accounts[account] ?? [], account) }
        if !decrypt.isEmpty { jobs.append(.decrypt(decrypt)) }
        uploadReady = []
        uploadAfter = false
        // Without a known account, ask who the save is for.
        if unknown.isEmpty { runNext() } else { open(.account(HandoffDraft(operation: .encrypt, scopedIDs: unknown, continuing: true))) }
    }
    private func forget() {
        jobs = []
        uploadAfter = false
        uploadReady = []
        comeBack = false
    }
    private func runNext() {
        guard !model.busy else { return }
        guard !jobs.isEmpty else { return finishJobs() }
        switch jobs.removeFirst() {
        case .encrypt(let ids, let account):
            model.encrypt(Array(ids), for: account, start: true)
        case .decrypt(let ids): model.decrypt(ids, start: true)
        }
        // Not started and not waiting for the PS5 either: there is nothing to come back for.
        if !model.busy, model.waitingForPS5.isEmpty { forget() }
    }
    private func finishJobs() {
        if comeBack { comeBack = false; open(.send); return }
        guard uploadAfter, !uploadReady.isEmpty else { return }
        let ready = uploadReady
        forget()
        if let version = model.version(with: ready) { send(version) }
    }
    private func workEnded() {
        // The last results may arrive in the same update as this change.
        if uploadAfter, let work = model.finishedWork, work.operation == .encrypt { uploadReady.formUnion(work.saves) }
        if model.problem != nil {
            jobs = []
            // A failed encryption can still go on later. Anything else is over.
            if model.problemOperation != .encrypt { forget() }
            return
        }
        // It starts once the PS5 is done, and comes back here after that.
        guard model.waitingForPS5.isEmpty else { return }
        guard model.line.pending(.encrypt).isEmpty else { jobs = []; return }
        runNext()
    }
    /// The page stays where it is.
    private func encryptOnly(_ ids: Set<UUID>) {
        guard ids.allSatisfy({ model.originalAccount(of: [$0]) != nil }) else { return open(.account(HandoffDraft(operation: .encrypt, scopedIDs: ids))) }
        carryOut(decrypt: [], encrypt: ids)
    }

    // MARK: Uploading

    /// The window asks for the version when there are several and none is given.
    private func send(_ game: String, _ version: String?) {
        if model.sendPhase == .sent { model.dismissTransfer() }
        sendGame = game
        sendVersion = version
        open(.send)
    }
    private func send(_ version: GameVersion) { send(version.game, version.id) }
    /// Edited saves are encrypted from the upload window, which goes on afterwards.
    /// If nobody knows who they are for, that is asked first.
    private func prepare(_ ids: Set<UUID>) {
        if ids.allSatisfy({ model.originalAccount(of: [$0]) != nil }) { carryOut(decrypt: [], encrypt: ids) }
        else { open(.account(HandoffDraft(operation: .encrypt, scopedIDs: ids, thenUpload: true))) }
    }
    // MARK: Pages

    private func openSettings(_ next: SettingsPage) {
        settingsPath = []
        settingsPage = next
        settingsDirect = true
        page = .settings
    }
    private func go(_ next: PadPage) {
        switch next {
        case .console: openSettings(.console)
        case .storage: openSettings(.storage)
        default:
            settingsDirect = false
            page = next
        }
    }
    private func resign() {
        if model.librarySaves().contains(where: { $0.kind != .decrypted }) { open(.account(HandoffDraft(operation: .resign))) } else { open(.resignFiles) }
    }
    private func edit(_ copy: UUID, _ file: SaveFile) {
        let title = model.librarySaves().first { $0.id == copy }.map { model.title(of: $0) } ?? file.name
        editing = EditorRequest(copy: copy, path: file.path, title: title)
    }
    private var saveActions: LibraryActions {
        LibraryActions(download: { model.dismissTransfer(); open(.get) },
                       encrypt: { ids, upload in open(.account(HandoffDraft(operation: .encrypt, scopedIDs: ids, thenUpload: upload))) },
                       resign: { ids in open(.account(HandoffDraft(operation: .resign, scopedIDs: ids))) })
    }
    private var actions: PadActions {
        PadActions(library: saveActions, go: { go($0) }, resign: { resign() }, region: { open(.region) },
                   swap: { slots, title, game, backup in
                       forget()
                       uploadAfter = true
                       model.swap(slots, title: title, game: game, backup: backup)
                       page = .game(game)
                   }, signIn: { openSettings(.garlicSaves) }, dashboard: $dashboard, showTransfer: { showTransfer() }, showWork: { open(.work) },
                   pickFiles: { open(.pickFiles) }, pickEncrypted: { open(.encryptedFiles) },
                   sendGame: { send($0, nil) }, sendVersion: { send($0) }, encryptOnly: { encryptOnly($0) },
                   edit: { edit($0, $1) }, replace: { open(.replace($0, $1)) }, details: { open(.facts($0)) }, backups: { open(.backups($0)) }, ask: { question = $0 },
                   advance: { steps in carryOut(decrypt: steps.decrypt, encrypt: steps.encrypt) })
    }
    @ViewBuilder private func content(_ page: PadPage) -> some View {
        switch page {
        case .games: GamesPage(model: model, library: library, look: look, style: style, actions: actions)
        case .game(let id): GamePage(model: model, library: library, gameID: id, look: look, style: style, actions: actions).id(id)
        case .swap: SwapPage(model: model, library: library, swap: swap, look: look, actions: actions)
        case .activity: PadActivityPage(model: model, progress: model.workProgress, library: library, look: look, style: style, actions: actions)
        case .settings, .console, .storage: settings
        }
    }
    private var settings: some View {
        SettingsView(model: model, look: look, page: $settingsPage, path: $settingsPath, showsPage: settingsDirect, back: { page = .games },
                     storage: { AnyView(StoragePage(model: model, library: library, look: look) { model.fillShelves() }) })
    }

    @ViewBuilder private func view(of window: AppWindow) -> some View {
        switch window {
        case .get: GetWindow(model: model, library: library, look: look) { self.window = nil }
        case .send:
            UploadWindow(model: model, look: look, gameID: sendGame ?? "", firstVersion: sendVersion, encrypt: { prepare($0) }, hidWhilePreparing: { comeBack = true })
        case .work: WorkWindow(model: model, look: look) { self.window = nil }
        case .region: RegionWindow(model: model, look: look) { self.window = nil }
        case .account(let draft):
            ChooseAccountWindow(draft: draft, model: model, look: look) { ids, target in
                uploadAfter = draft.thenUpload
                if !draft.continuing { jobs = []; uploadReady = [] }
                let start = draft.thenUpload ? true : nil
                if draft.operation == .resign { model.resign(ids, for: target, start: start) } else { model.encrypt(ids, for: target, start: start) }
            }
        case .resignFiles:
            ImportAccountWindow(model: model, look: look, title: "Re-sign a Save") { if let target = try? model.targetAccount() { open(.pickToResign(target)) } }
        case .encryptedFiles:
            ImportAccountWindow(model: model, look: look, title: "Add an Encrypted Save", unchanged: true) { if let target = try? model.targetAccount() { open(.pickEncrypted(target)) } }
        case .facts(let entry): SaveFacts(model: model, entry: entry, look: look) { self.window = nil }
        case .backups(let entry):
            if let copy = entry.editable { BackupsWindow(model: model, copy: copy.id, title: entry.title, look: look) { self.window = nil } }
        case .pickFiles: picker { model.importPicked($0) }
        case .pickToResign(let target): picker { model.addFiles($0, .resign(target)) }
        case .pickEncrypted(let target):
            picker { files in
                forget()
                // They are here to be sent, so the upload window comes next.
                model.addFiles(files, .asTheyAre(target)) { ids in uploadReady = ids; uploadAfter = true }
            }
        case .replace(let copy, let file): picker { if let url = $0.first { model.replaceFile(file.path, of: copy, with: url) } }
        }
    }
    private func picker(_ use: @escaping ([URL]) -> Void) -> some View {
        FilePicker { urls in window = nil; if !urls.isEmpty { use(urls) } }.ignoresSafeArea()
    }

    // MARK: Body

    private var pages: some View {
        PadRootView(model: model, page: page, look: look, showWork: { open(.work) }, showTransfer: { showTransfer() }) { content($0) }
            .modifier(SaveToolWindows(model: model, library: library, active: true))
            .overlay { if let question { DeleteQuestionWindow(question: question, look: look) { self.question = nil } } }
            .sheet(item: $model.saveExport, onDismiss: { SaveExportFiles.removeOld() }) { request in
                ShareWindow(file: request.file) { done in model.finishExport(request, done: done) }.presentationDetents([.medium, .large]).ignoresSafeArea()
            }
            .fullScreenCover(item: $editing, onDismiss: closed) { request in SaveEditorPage(model: model, request: request, look: look) { editing = nil } }
            .alert(Text(verbatim: model.fileNotice?.title ?? ""), isPresented: Binding(get: { model.fileNotice != nil }, set: { if !$0 { model.fileNotice = nil } }), presenting: model.fileNotice) { _ in
                Button("OK", role: .cancel) {}
            } message: { notice in Text(verbatim: notice.message) }
    }
    var body: some View {
        // Kept apart, or the compiler gives up on one long expression.
        AnyView(pages)
            .background { Color.clear.sheet(item: $window, onDismiss: closed) { window in view(of: window).tint(look.accent) } }
            .tint(look.accent)
            .onChange(of: model.finishedWork) { _, work in if uploadAfter, let work, work.operation == .encrypt { uploadReady.formUnion(work.saves) } }
            .onChange(of: model.busy) { _, busy in if !busy { workEnded() } }
            .onChange(of: covered) { _, covered in if !covered, nextWindow != nil { openWaiting() } }
            .onChange(of: model.transferKind) { _, kind in if let kind { lastKind = kind } }
            .onChange(of: model.transferCalls) { _, _ in called() }
            // The upload window does not come back by itself any more, so the PS5 has nobody to look for.
            .onChange(of: comeBack) { _, back in if !back, window?.id != AppWindow.send.id { model.wantsPorch = false } }
            .onChange(of: page) { _, page in
                switch page {
                case .settings, .console, .storage: Task { await model.checkAccount() }
                default: break
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.setForeground(phase == .active)
                if phase == .active {
                    Task {
                        // Whatever somebody deleted in the Files app meanwhile goes first.
                        await model.forgetRemovedFolders()
                        model.fillShelves()
                    }
                    AppIconStore.shared.start()
                }
            }
    }
}
