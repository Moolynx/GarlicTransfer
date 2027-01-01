import SwiftUI
import GarlicCore

@main struct GarlicTransferApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        WindowGroup {
            AppShell(model: model, library: model.library).modifier(OwnTextSize()).preferredColorScheme(model.looks.mode.scheme)
        }
        // iPadOS brought something to the cloud, or back, while the app was asleep.
        .backgroundTask(.urlSession(CloudMover.name)) { await wake() }
    }
    @MainActor private func wake() async { await model.cloud.woke() }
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
    case get, send, work, setup, local, status, activity, cloud, cloudJob
    case account(HandoffDraft)
    /// Starts with this game, or with any.
    case region(String?)
    /// A shared save of another region needs the key of the user's own one.
    case key(SharedImport, edit: Bool)
    /// With a save, only that one is ticked when something comes back.
    case facts(SaveEntry), backups(String, UUID?)
    case pickFiles
    case replace(UUID, SaveFile), newFiles(UUID)

    var id: String {
        switch self {
        case .get: return "get"
        case .send: return "send"
        case .region: return "region"
        case .work: return "work"
        case .setup: return "setup"
        case .local: return "local"
        case .status: return "status"
        case .activity: return "activity"
        case .cloud: return "cloud"
        case .cloudJob: return "cloud job"
        case .account(let draft): return "account" + draft.id.uuidString
        case .key(let shared, _): return "key" + shared.place.path
        case .facts(let entry): return "facts" + entry.id.uuidString
        case .backups(let game, let save): return "backups" + game + (save?.uuidString ?? "")
        case .pickFiles: return "pick"
        case .replace(let copy, let file): return copy.uuidString + file.path
        case .newFiles(let copy): return "new" + copy.uuidString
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
    @StateObject private var community = CommunityStore()
    @StateObject private var editors = EditorStore()
    @State private var page = PadPage.games
    @State private var settingsPage = SettingsPage.appearance
    @State private var settingsPath: [SettingsPage] = []
    /// Another page led to one page of the settings, so a narrow window starts with it.
    @State private var settingsDirect = false
    @State private var window: AppWindow?
    @State private var nextWindow: AppWindow?
    /// The next window was not asked for by a tap, but because the PS5 needs somebody.
    @State private var nextCalled = false
    /// A window is on the screen, also while it still goes away.
    @State private var shown = false
    @State private var editing: EditorRequest?
    @State private var question: AppQuestion?
    /// The PS5 status and the activity are not windows of their own. They hang below their buttons.
    @State private var dashboard = false
    @State private var activity = false
    @State private var width: CGFloat = 1000

    // MARK: Colours

    private var look: PadLook { model.looks.colours(scheme, covers: covers) }
    private var style: LibraryStyle { LibraryStyle(accent: look.accent, button: look.button, surface: look.raised, background: look.ground, covers: covers) }

    // MARK: Windows

    /// Something else is in front that the next window has to wait for.
    private var covered: Bool {
        window != nil || dashboard || activity || editing != nil || question != nil || model.importQuestion != nil || model.saveExport != nil || model.fileNotice != nil
    }
    private func open(_ next: AppWindow) {
        guard covered else { window = next; return }
        nextCalled = false
        nextWindow = next
        window = nil
        dashboard = false
        activity = false
        openWaiting()
    }
    /// The share window comes once the window of the export is gone.
    private func offerExport() {
        guard !covered, let ready = model.readyExport else { return }
        model.readyExport = nil
        model.saveExport = ready
    }
    /// The PS5 status, below its button where there is one.
    private func showStatus() {
        switch page {
        case .games, .game, .community: if width >= 700, window == nil { dashboard = true } else { open(.status) }
        case .log, .settings, .console, .storage: open(.status)
        }
    }
    /// The last window needs a moment to go. The system drops a window that comes too early.
    private func openWaiting() {
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            // When much else runs, the last one needs longer.
            for _ in 0..<15 where shown && window == nil { try? await Task.sleep(nanoseconds: 200_000_000) }
            closed()
        }
    }
    private func closed() {
        // The upload window forgets its games only when nothing is on its way.
        if window == nil, !model.working, model.transferProblem == nil, !comeBack, nextWindow == nil { choice = SendChoice() }
        offerExport()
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
        activity = false
    }
    @State private var lastKind: TransferKind?
    private func showTransfer() {
        if model.transferKind == .pair || (model.transferProblem != nil && lastKind == .pair) { openSettings(.console) } else { open(lastKind == .send ? .send : .get) }
    }

    // MARK: One job after the other

    /// What still has to be encrypted, and for whom.
    @State private var jobs: [(saves: Set<UUID>, account: String)] = []
    /// Open the upload window with these once every save is ready.
    @State private var uploadAfter = false
    @State private var uploadReady: Set<UUID> = []
    /// The upload window was hidden while its saves were being encrypted.
    @State private var comeBack = false
    @State private var choice = SendChoice()
    /// Export the encrypted save as soon as it is ready.
    @State private var exportAfter = false

    /// Encrypts for the account each save came from.
    private func encryptForOwners(_ ids: Set<UUID>) {
        guard model.canDecrypt else { return }
        var accounts: [String: Set<UUID>] = [:], unknown = Set<UUID>()
        for id in ids {
            if let account = model.originalAccount(of: [id]) { accounts[account, default: []].insert(id) } else { unknown.insert(id) }
        }
        jobs = accounts.sorted { $0.key < $1.key }.map { (saves: $0.value, account: $0.key) }
        uploadReady = []
        uploadAfter = false
        exportAfter = false
        // Without a known account, ask who the save is for.
        if unknown.isEmpty { runNext() } else { open(.account(HandoffDraft(saves: unknown, continuing: true))) }
    }
    private func forget() {
        jobs = []
        uploadAfter = false
        uploadReady = []
        comeBack = false
        exportAfter = false
    }
    private func runNext() {
        guard !model.busy else { return }
        guard !jobs.isEmpty else { return finishJobs() }
        let job = jobs.removeFirst()
        model.encrypt(Array(job.saves), for: job.account, start: true)
        // Not started and not waiting for the PS5 either: there is nothing to come back for.
        if !model.busy, model.waitingForPS5.isEmpty { forget() }
    }
    private func finishJobs() {
        if comeBack { comeBack = false; open(.send); return }
        guard uploadAfter, !uploadReady.isEmpty else { return }
        let ready = uploadReady
        forget()
        guard let version = model.version(with: ready) else { return }
        // A shared save is a save of its game now.
        if page == .community { page = .game(version.game) }
        send(SendChoice(version))
    }
    private func workEnded() {
        // The last results may arrive in the same update as this change.
        if uploadAfter, let work = model.finishedWork, work.operation == .encrypt { uploadReady.formUnion(work.saves) }
        if model.problem != nil {
            jobs = []
            // A failed encryption can still go on later. Anything else is over.
            if model.problemOperation != .encrypt, !model.isForUpload(model.workRun) { forget() }
            return
        }
        // It starts once the PS5 is done, and comes back here after that.
        guard model.waitingForPS5.isEmpty else { return }
        guard model.line.pending(.encrypt).isEmpty else { jobs = []; return }
        runNext()
    }
    /// The page stays where it is, and the save is encrypted first when it has to be.
    private func exportEncrypted(_ entry: SaveEntry) {
        if let ready = entry.result, entry.step != .encrypt { return model.exportResult(ready.id) }
        guard let copy = entry.editable, model.canDecrypt else { return }
        if model.originalAccount(of: [copy.id]) != nil { encryptForOwners([copy.id]) } else { forget(); open(.account(HandoffDraft(saves: [copy.id]))) }
        exportAfter = true
    }

    // MARK: Uploading

    private func send(_ next: SendChoice) {
        if model.sendPhase == .sent { model.dismissTransfer() }
        choice = next
        open(.send)
    }
    /// Edited saves are encrypted from the upload window, which goes on afterwards.
    /// If nobody knows who they are for, that is asked first.
    private func prepare(_ ids: Set<UUID>) {
        if ids.allSatisfy({ model.originalAccount(of: [$0]) != nil }) { encryptForOwners(ids) }
        else { open(.account(HandoffDraft(saves: ids, thenUpload: true))) }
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
    /// A shared save on its way into the app. One of another region needs a key first, when the app knows none.
    private func bring(_ shared: SharedImport, edit: Bool) {
        guard shared.moves, model.regionKeys[shared.game] == nil else { return take(shared, edit: edit, nil) }
        // Its files are temporary ones, and somebody may look for a save for a while.
        model.pickingFiles = true
        Task {
            await model.findKey(shared.game)
            if model.regionKeys[shared.game] != nil { take(shared, edit: edit, nil) } else { open(.key(shared, edit: edit)) }
        }
    }
    private func take(_ shared: SharedImport, edit: Bool, _ key: KeySource?) {
        forget()
        if edit { model.keepShared(shared, key: key) { page = .game(shared.game) } } else {
            uploadAfter = true
            model.prepareShared(shared, key: key)
        }
        model.pickingFiles = false
    }
    // MARK: Opening a save

    /// The upload window comes once the editor is gone.
    private func leaveEditor(upload next: SendChoice) {
        if model.sendPhase == .sent { model.dismissTransfer() }
        choice = next
        nextCalled = false
        nextWindow = .send
        editing = nil
    }
    /// An encrypted save that is there already needs nothing from the pages.
    private func leaveEditor(export entry: SaveEntry) {
        if let ready = entry.result, entry.step != .encrypt { return model.exportResult(ready.id) }
        editing = nil
        Task { try? await Task.sleep(nanoseconds: 700_000_000); exportEncrypted(entry) }
    }
    /// Opens as soon as it is decrypted, if somebody still waits for it.
    @State private var openAfter: UUID?
    private func edit(_ copy: UUID, _ file: SaveFile) {
        guard let game = model.librarySaves().first(where: { $0.id == copy })?.gameID else { return }
        editing = EditorRequest(game: game, copy: copy, path: file.path)
    }
    private func openSave(_ entry: SaveEntry, _ path: String?) {
        if let copy = entry.editable { editing = EditorRequest(game: entry.gameID, copy: copy.id, path: path); return }
        if model.entryWork()[entry.id] != nil { open(.work); return }
        guard entry.step == .decrypt, let original = entry.original else {
            question = .notice("This Save Is Encrypted", "The app cannot open it. An upload signs it for your account if needed.")
            return
        }
        if let obstacle = model.decryptObstacle(entry) {
            question = .notice("This Save Is Encrypted", "It has to be decrypted before it can be opened. " + obstacle + ".")
            return
        }
        question = AppQuestion(title: "This Save Is Encrypted", message: "Decrypt \(entry.title) now? It opens as soon as it is ready. The original from your PS5 stays as it is.", answers: [
            .init(title: "Decrypt and Open") { openAfter = entry.id; model.decrypt([original.id], start: true) }])
    }
    /// Only opens by itself when nobody went somewhere else. Otherwise the page offers it.
    private func opened(_ work: FinishedWork) {
        guard let wanted = openAfter, let entry = model.gameEntries().flatMap(\.entries).first(where: { $0.id == wanted }), let copy = entry.editable, work.saves.contains(copy.id) else { return }
        openAfter = nil
        guard page == .game(entry.gameID), !covered || window?.id == AppWindow.work.id else { return }
        model.dismissFinishedWork()
        if window == nil { openSave(entry, nil) } else {
            window = nil
            Task { try? await Task.sleep(nanoseconds: 700_000_000); if !covered { openSave(entry, nil) } }
        }
    }
    private var actions: PadActions {
        PadActions(download: { model.dismissTransfer(); open(.get) }, go: { go($0) }, region: { open(.region($0)) }, bring: { bring($0, edit: $1) }, signIn: { openSettings(.garlicSaves) }, dashboard: $dashboard, activity: $activity, showActivity: { open(.activity) }, showCloud: { open(.cloud) }, showCloudJob: { open(.cloudJob) }, checkSetup: { open(.setup) }, showTransfer: { showTransfer() }, showWork: { open(.work) },
                   pickFiles: { open(.pickFiles) },
                   send: { send($0) }, exportEncrypted: { exportEncrypted($0) },
                   open: { openSave($0, $1) }, edit: { edit($0, $1) }, replace: { open(.replace($0, $1)) }, newFiles: { open(.newFiles($0)) }, details: { open(.facts($0)) }, backups: { open(.backups($0, $1)) }, ask: { question = $0 })
    }
    @ViewBuilder private func content(_ page: PadPage) -> some View {
        switch page {
        case .games: GamesPage(model: model, library: library, look: look, style: style, actions: actions)
        case .game(let id): GamePage(model: model, library: library, editors: editors, gameID: id, look: look, style: style, actions: actions).id(id)
        case .community: CommunityPage(model: model, library: library, store: community, look: look, style: style, actions: actions)
        case .log: LogPage(model: model, look: look) { self.page = .games }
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
            UploadWindow(model: model, look: look, choice: $choice, encrypt: { prepare($0) }, hidWhilePreparing: { comeBack = true })
        case .work: WorkWindow(model: model, look: look) { self.window = nil }
        case .local: LocalJobWindow(model: model, store: model.localJob, look: look) { self.window = nil }
        case .status:
            DashboardWindow(model: model, look: look, hangs: false, pair: { openSettings(.console) }, signIn: { openSettings(.garlicSaves) }, check: { open(.setup) }, ask: { question = $0 }) { self.window = nil }.modifier(WindowSize(wide: false))
        case .activity: ActivityWindow(model: model, progress: model.workProgress, library: library, cloud: model.cloud, look: look, hangs: false, actions: actions) { self.window = nil }.modifier(WindowSize(wide: false))
        case .cloud: CloudImportWindow(model: model, cloud: model.cloud, look: look, showJob: { open(.cloudJob) }) { self.window = nil }
        case .cloudJob: CloudJobWindow(model: model, cloud: model.cloud, work: model.workProgress, look: look, openGame: { page = .game($0) }) { self.window = nil }
        case .setup:
            SetupWindow(model: model, look: look, signIn: { self.window = nil; openSettings(.garlicSaves) }, pair: { self.window = nil; openSettings(.console) }) { self.window = nil }
        case .region(let game): RegionWindow(model: model, look: look, start: game) { open(.work) }
        case .key(let shared, let edit):
            KeyWindow(model: model, look: look, game: shared.game, cancel: {
                self.window = nil
                model.pickingFiles = false
                TempFiles.remove([shared.place])
            }) { key in
                self.window = nil
                take(shared, edit: edit, key)
            }
        case .account(let draft):
            ChooseAccountWindow(draft: draft, model: model, look: look) { ids, target in
                uploadAfter = draft.thenUpload
                if !draft.continuing { jobs = []; uploadReady = [] }
                model.encrypt(ids, for: target, start: draft.thenUpload ? true : nil)
            }
        case .facts(let entry): SaveFacts(model: model, entry: entry, look: look) { self.window = nil }
        case .backups(let game, let save): BackupsWindow(model: model, library: library, cloud: model.cloud, game: game, only: save, look: look, showCloud: { open(.cloudJob) }) { self.window = nil }
        case .pickFiles: picker(folders: true) { model.importPicked($0) }
        case .replace(let copy, let file): picker { if let url = $0.first { model.replaceFile(file.path, of: copy, with: url) } }
        case .newFiles(let copy): picker { urls in if let file = urls.first { model.addNewFile(file, to: copy) { question = $0 } } }
        }
    }
    private func picker(folders: Bool = false, _ use: @escaping ([URL]) -> Void) -> some View {
        FilePicker(folders: folders) { urls in window = nil; if !urls.isEmpty { use(urls) } }.ignoresSafeArea()
    }

    /// Encrypted saves were picked. Only the person knows whether they are meant to stay like that.
    private var importQuestion: Binding<AppQuestion?> {
        Binding(get: {
            model.importQuestion.map { files in
                AppQuestion(id: files.id, title: files.files.count == 1 ? "This Save Is Encrypted" : "These Saves Are Encrypted", answers: [
                    .init(title: "Decrypt", detail: "To open and edit it here") { model.add(files, .decrypt) },
                    .init(title: "Keep Encrypted", detail: "To upload it without edits. It is signed for your account first") {
                        forget()
                        // They are here to be sent, so the upload window comes next. Whose they are does not matter before that.
                        model.add(files, .asTheyAre("")) { ids in uploadReady = ids; uploadAfter = true }
                    }], cancelled: { model.drop(files) })
            }
        }, set: { if $0 == nil { model.importQuestion = nil } })
    }

    // MARK: Body

    private var pages: some View {
        PadRootView(model: model, page: page, look: look, showWork: { open(.work) }, showTransfer: { showTransfer() }, showStatus: { showStatus() }, ask: { question = $0 }, showLocal: { open(.local) }, showCloud: { open(.cloudJob) }, showGame: { page = .game($0) }) { content($0) }
            .environment(\.ask, AskAction { question = $0 })
            .onGeometryChange(for: CGFloat.self) { space in space.size.width } action: { value in width = value }
            .asks($question, look)
            .sheet(item: $model.saveExport, onDismiss: { model.cleanUp() }) { request in
                ShareWindow(file: request.file) { done in model.finishExport(request, done: done) }.presentationDetents([.medium, .large]).ignoresSafeArea()
            }
            .asks(importQuestion, look)
            .fullScreenCover(item: $editing, onDismiss: closed) { request in 
                EditorPage(model: model, library: library, store: editors, request: request, look: look, upload: { leaveEditor(upload: $0) }, encrypt: { leaveEditor(export: $0) }) { editing = nil }
            }
            .asks(Binding(get: { model.fileNotice.map { .notice($0.title, $0.message, id: $0.id) } }, set: { if $0 == nil { model.fileNotice = nil } }), look)
    }
    var body: some View {
        // Kept apart, or the compiler gives up on one long expression.
        AnyView(pages)
            .background { Color.clear.sheet(item: $window, onDismiss: { shown = false; closed() }) { window in view(of: window).tint(look.accent).modifier(AskRoom(look: look)).onAppear { shown = true } } }
            .tint(look.accent)
            .onChange(of: model.finishedWork) { _, work in
                if let work, work.operation == .decrypt { opened(work) }
                guard let work, work.operation == .encrypt else { return }
                if uploadAfter { uploadReady.formUnion(work.saves) }
                if exportAfter, let ready = work.saves.first { exportAfter = false; model.exportResult(ready) }
            }
            .onChange(of: model.busy) { _, busy in if !busy { workEnded() } }
            .onChange(of: model.readyExport?.id) { _, id in if id != nil, !covered { offerExport() } }
            .onReceive(model.localJob.$isLong.removeDuplicates()) { long in if long, !covered { window = .local } }
            .onReceive(model.localJob.$job.map { $0 == nil }.removeDuplicates()) { over in if over, window?.id == AppWindow.local.id { window = nil } }
            .onChange(of: covered) { _, covered in if !covered, nextWindow != nil || model.readyExport != nil { openWaiting() } }
            .onChange(of: model.transferKind) { _, kind in if let kind { lastKind = kind } }
            .onChange(of: model.transferCalls) { _, _ in called() }
            // The upload window does not come back by itself any more, so the PS5 has nobody to look for.
            .onChange(of: comeBack) { _, back in if !back, window?.id != AppWindow.send.id { model.wantsPorch = false } }
            .onChange(of: page) { _, page in
                openAfter = nil
                switch page {
                case .settings, .console, .storage: Task { await model.checkAccount() }
                default: break
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.setForeground(phase == .active)
                if phase == .background { model.keepLog(); model.cleanUp() }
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
