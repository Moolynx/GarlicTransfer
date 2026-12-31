import SwiftUI
import GarlicCore

/// One line of a panel: what it does, or why it cannot be used right now.
struct PanelLine: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    /// Why it cannot be used. It stands where the description is otherwise.
    let off: String?
    /// Deletes or loses something, so it is red.
    let final: Bool
    /// A thin line above it.
    let apart: Bool
    let action: @MainActor () -> Void
    init(_ title: String, _ detail: String = "", _ symbol: String, off: String? = nil, final: Bool = false, apart: Bool = false, _ action: @escaping @MainActor () -> Void) {
        id = title
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.off = off
        self.final = final
        self.apart = apart
        self.action = action
    }
}

/// A button whose lines hang below it, or above it further down on the page. The menus of the system
/// grow out of their button and cover it, so the larger ones of the app are panels, like the PS5 status.
struct PanelButton<Label: View>: View {
    let look: PadLook
    let lines: () -> [PanelLine]
    /// Gets whether the panel is open.
    @ViewBuilder let label: (Bool) -> Label
    @State private var open = false
    /// What was tapped. It waits until the panel is gone, or its window would not come up.
    @State private var next: (@MainActor () -> Void)?
    @State private var edge = Edge.top
    /// Where the button is. Nothing is drawn again when that changes, or scrolling would suffer.
    private final class Spot { var frame = CGRect.zero }
    @State private var spot = Spot()

    /// Below the button when there is room, or else above it, or beside it.
    private func side(_ lines: [PanelLine]) -> Edge {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow else { return .top }
        let need = PanelLines.height(lines) + 24, room = window.bounds.inset(by: window.safeAreaInsets), below = room.maxY - spot.frame.maxY, above = spot.frame.minY - room.minY
        if below >= need { return .top }
        if above >= need { return .bottom }
        return spot.frame.minX >= PanelLines.width + 24 ? .trailing : below >= above ? .top : .bottom
    }
    var body: some View {
        Button { edge = side(lines()); open = true } label: { label(open) }.buttonStyle(.plain).hoverEffect(.highlight)
            .onGeometryChange(for: CGRect.self) { space in space.frame(in: .global) } action: { value in spot.frame = value }
            .popover(isPresented: $open, arrowEdge: edge) {
                PanelLines(lines: lines(), look: look) { line in next = line.action; open = false }
                    .presentationBackground(look.raised).presentationCompactAdaptation(.popover)
                    .onDisappear { if let go = next { next = nil; Task { go() } } }
            }
    }
}
private struct PanelLines: View {
    let lines: [PanelLine]
    let look: PadLook
    let choose: (PanelLine) -> Void
    @State private var height: CGFloat = 0
    @ScaledMetric(relativeTo: .callout) private var row: CGFloat = PanelLines.row
    static let width: CGFloat = 350, row: CGFloat = 54
    static func height(_ lines: [PanelLine]) -> CGFloat { CGFloat(lines.count) * row + CGFloat(lines.filter(\.apart).count) * 13 + 16 }

    private func view(_ line: PanelLine) -> some View {
        let off = line.off != nil, words = line.off ?? line.detail
        return Button { choose(line) } label: {
            HStack(spacing: 15) {
                Image(systemName: line.symbol).font(.system(size: 18)).frame(width: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: line.title).font(.callout.weight(.medium))
                    if !words.isEmpty { Text(verbatim: words).font(.footnote).foregroundStyle(.secondary) }
                }.lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }.foregroundStyle(off ? Color.secondary : line.final ? Tone.red : Color.primary)
                .padding(.horizontal, 14).frame(minHeight: row).contentShape(RoundedRectangle(cornerRadius: Corner.row))
        }.buttonStyle(.plain).hoverEffect(.highlight).disabled(off)
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(lines) { line in
                    if line.apart { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 14).padding(.vertical, 6) }
                    view(line)
                }
            }.padding(8).onGeometryChange(for: CGFloat.self) { space in space.size.height } action: { value in height = value }
        }
        .scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(.top)
        .frame(width: Self.width, height: min(700, height > 0 ? height : Self.height(lines)))
    }
}
/// The same lines in a menu of the system, where somebody holds a finger on something.
struct PanelMenuLines: View {
    let lines: [PanelLine]
    var body: some View {
        ForEach(lines) { line in
            if line.apart { Divider() }
            MenuLine(LocalizedStringKey(line.title), (line.off ?? line.detail).isEmpty ? nil : Text(verbatim: line.off ?? line.detail), symbol: line.symbol, role: line.final ? .destructive : nil) { line.action() }.disabled(line.off != nil)
        }
    }
}

// MARK: Why something cannot be used

@MainActor extension Model {
    /// The app works on something else.
    var busyWords: String? { busy || shelving ? "Wait until the other work is done" : nil }
    /// Why nothing can be imported from the PS5 right now.
    var importObstacle: String? {
        if canDownload { return nil }
        if working { return String(workingWords.dropLast()) }
        if !signedIn { return "Sign in to GarlicSaves first" }
        if searching { return "The app is looking for your PS5" }
        guard let console = selectedConsole else { return "Your PS5 was not found on your network" }
        return console.isPaired ? "Your PS5 is not ready" : "Pair your PS5 in Settings first"
    }
    /// Why nothing can be uploaded right now.
    var uploadObstacle: String? { working ? String(workingWords.dropLast()) : nil }
    func decryptObstacle(_ entry: SaveEntry?) -> String? {
        if let blocked = entry?.original?.blocked { return blocked.hasSuffix(".") ? String(blocked.dropLast()) : blocked }
        if !signedIn { return "Sign in to GarlicSaves first" }
        return canDecrypt ? nil : "Wait until the other work is done"
    }
}

// MARK: The panels

@MainActor func getLines(_ model: Model, _ actions: PadActions) -> [PanelLine] {
    var lines = [PanelLine("Import from PS5", "Pick games and copy their saves here", "gamecontroller", off: model.importObstacle) { actions.library.download() },
                 PanelLine("Import from Files", "Add a save already on this \(Here.device)", "folder", off: model.busy ? model.busyWords : nil) { actions.pickFiles() }]
    if model.cloud.allowed { lines.append(PanelLine("Import from Cloud", "Your backups on GarlicSaves", "cloud") { actions.showCloud() }) }
    lines.append(PanelLine("Import from Community", "Saves other players shared", "person.2") { actions.go(.community) })
    return lines
}
/// - Parameter game: on the page of a game, only its saves count.
@MainActor func regionLines(_ model: Model, _ actions: PadActions, game: GameEntries? = nil, apart: Bool = false) -> [PanelLine] {
    let off = model.busy ? model.busyWords : nil
    let decrypted = game.map { $0.tops.contains { $0.editable != nil } } ?? true, encrypted = game.map { $0.entries.contains { $0.original != nil || $0.result != nil } } ?? true
    return [PanelLine("Change Region", "Such as American to European", "globe", off: off ?? (decrypted ? nil : "Decrypt a save of this game first"), apart: apart) { actions.region(game?.id) },
            PanelLine("Re-sign a Save", "Move a save to another PSN account", "person", off: off ?? (encrypted ? nil : "This game has no encrypted save")) { actions.resign(game?.id) }]
}
/// What can be done with all saves of a game at once.
/// - Parameter page: on the page of the game, which has a button for the upload.
@MainActor func gameLines(_ model: Model, _ game: GameEntries, _ actions: PadActions, page: Bool, select: (() -> Void)? = nil) -> [PanelLine] {
    let count = game.entries.count, older = model.earlierCopies(game), current = game.tops.count
    let locked = Set(game.tops.filter { $0.step == .decrypt }.compactMap(\.original).filter { $0.blocked == nil }.map(\.id))
    // The folders in the Files app, those of earlier copies too.
    let folders = Set(game.entries.flatMap(\.copies).filter { $0.kind == .decrypted }.map(\.id)), originals = Set(game.tops.compactMap { $0.original?.id })
    var lines: [PanelLine] = []
    if !page {
        lines.append(PanelLine("Upload to PS5", game.versions.count > 1 ? "You choose which version" : count == 1 ? "" : "All \(count) saves go together", "arrow.up.to.line", off: model.uploadObstacle) { actions.send(SendChoice(game.id)) })
    }
    if !locked.isEmpty { lines.append(PanelLine("Decrypt All", locked.count == 1 ? "1 save is still encrypted" : "\(locked.count) saves are still encrypted", "lock.open", off: model.decryptObstacle(nil)) { model.decrypt(locked) }) }
    if let select { lines.append(PanelLine("Select Saves", "To upload, export or delete several", "checkmark.circle") { select() }) }
    if !folders.isEmpty || model.cloud.allowed { lines.append(PanelLine("Backup / Restore", model.cloud.allowed ? "On this \(Here.device) or in the cloud" : "On this \(Here.device)", "clock.arrow.circlepath") { actions.backups(game.id) }) }
    if page { lines += regionLines(model, actions, game: game, apart: true) }
    if !folders.isEmpty { lines.append(PanelLine("Show in Files", "The decrypted files of this game", "folder", apart: page) { model.showInFiles(folders) }) }
    lines.append(PanelLine("Export All", "The originals from PS5", "square.and.arrow.up", off: originals.isEmpty ? "There are no originals from PS5" : nil, apart: page && folders.isEmpty) { model.exportOriginals(originals, name: game.name) })
    var apart = true
    let deletes = "Wait until the other work is done"
    if !older.free.isEmpty {
        let room = model.size(model.room(of: older.needed)), stay = older.needed.count == 1 ? " 1 earlier copy stays, because your backups need it (\(room))." : " \(older.needed.count) earlier copies stay, because your backups need them (\(room))."
        lines.append(PanelLine("Delete Earlier Copies", current == 1 ? "Your current save stays" : "Your \(current) current saves stay", "trash", off: model.canDelete(older.free) ? nil : deletes, final: true, apart: true) {
            actions.ask(model.question(deleting: older.free, named: "Earlier Copies", note: older.needed.isEmpty ? "" : stay))
        })
        apart = false
    } else if !older.needed.isEmpty {
        lines.append(PanelLine("Delete Earlier Copies", "", "trash", off: "Your backups need them (\(model.size(model.room(of: older.needed))))", final: true, apart: true) {})
        apart = false
    }
    lines.append(PanelLine("Delete Game", "Nothing on your PS5 is touched", "trash", off: model.canDelete(game.entries) ? nil : deletes, final: true, apart: apart) { actions.ask(model.question(deleting: game.entries, named: game.name)) })
    return lines
}
/// What can be done with the saves of one date.
@MainActor func dayLines(_ model: Model, _ version: GameVersion, _ actions: PadActions) -> [PanelLine] {
    let count = version.entries.count, locked = Set(version.entries.filter { $0.step == .decrypt }.compactMap(\.original).filter { $0.blocked == nil }.map(\.id)), originals = Set(version.entries.compactMap { $0.original?.id })
    var lines = [PanelLine("Upload to PS5", count == 1 ? "This save" : "All \(count) saves of this date go together", "arrow.up.to.line", off: model.uploadObstacle) { actions.send(SendChoice(version)) }]
    if !locked.isEmpty { lines.append(PanelLine("Decrypt All", locked.count == 1 ? "1 save is still encrypted" : "\(locked.count) saves are still encrypted", "lock.open", off: model.decryptObstacle(nil)) { model.decrypt(locked) }) }
    lines.append(PanelLine("Export All", "The originals from PS5", "square.and.arrow.up", off: originals.isEmpty ? "There are no originals from PS5" : nil) { model.exportOriginals(originals, name: GameTitles.name(version.game)) })
    lines.append(PanelLine("Delete", "Nothing on your PS5 is touched", "trash", off: model.canDelete(version.entries) ? nil : "Wait until the other work is done", final: true, apart: true) { actions.ask(model.question(deleting: version)) })
    return lines
}
/// What can be done with a save while something is done with it, or while it waits for that.
@MainActor func workLines(_ model: Model, _ entry: SaveEntry, _ work: EntryWork, _ actions: PadActions) -> [PanelLine] {
    var lines: [PanelLine] = []
    let waits = model.waitingForPS5.contains(work.operation)
    if work.running { lines.append(PanelLine("Show Progress", "What the app is doing", "list.bullet.rectangle") { actions.showWork() }) } else {
        lines.append(PanelLine(model.restingWork?.interrupted == true ? "Resume" : "Start", "Goes on where it stopped", "play", off: waits ? "Starts when your PS5 is done" : model.busyWords ?? (model.signedIn ? nil : "Sign in to GarlicSaves first")) { model.start(work.operation) })
    }
    if let job = model.waitingJob(of: entry) {
        lines.append(PanelLine("Cancel", work.operation == .decrypt ? "The save stays here, still encrypted" : "Your edits stay here", "xmark", off: model.canTakeOut(job) ? nil : "Wait until the other work is done") { Task { await model.takeOut([job.id]) } })
    }
    return lines
}
/// What can be done with one save.
/// - Parameter editor: whether the game has an editor.
@MainActor func saveLines(_ model: Model, _ entry: SaveEntry, _ version: GameVersion?, _ actions: PadActions, editor: Bool, files: (() -> Void)?) -> [PanelLine] {
    var lines: [PanelLine] = []
    if entry.editable != nil {
        lines.append(PanelLine(editor ? "Open in Editor" : "Open in Hex Editor", editor ? "The newest file of this save" : "There is no editor for this save", "slider.horizontal.3") { actions.open(entry, nil) })
        if let files { lines.append(PanelLine("Files", "Show all files in this save", "folder") { files() }) } else if let copy = entry.editable?.id { lines.append(PanelLine("Show in Files", "The folder of this save", "folder") { model.showInFiles([copy]) }) }
    } else if entry.step == .decrypt {
        lines.append(PanelLine("Decrypt", "To open and edit it", "lock.open", off: model.decryptObstacle(entry)) { if let id = entry.original?.id { model.decrypt([id]) } })
    }
    if let version {
        let others = version.entries.count > 1 ? "The other saves go along unchanged" : ""
        lines.append(PanelLine(entry.step == .encrypt ? "Encrypt and Upload" : "Upload to PS5", others, "arrow.up.to.line", off: model.uploadObstacle) {
            // Only the edits of this save go. The others go as the PS5 made them.
            var choice = SendChoice(version)
            choice.ticked[version.game] = [entry.id]
            if let game = model.gameEntries().first(where: { $0.id == version.game }) { choice.back[version.game] = model.left(game, version, [entry.id]) }
            actions.send(choice)
        })
    }
    lines.append(PanelLine("Export", "A copy for Files or another app", "square.and.arrow.up", off: model.busy ? model.busyWords : nil) { actions.ask(model.exportQuestion(entry, actions)) })
    lines.append(PanelLine("Details", "Name, account and more", "info.circle") { actions.details(entry) })
    lines.append(PanelLine("Delete", "Nothing on your PS5 is touched", "trash", off: model.canDelete([entry]) ? nil : "Wait until the other work is done", final: true, apart: true) { actions.ask(model.question(deleting: entry)) })
    return lines
}
@MainActor extension Model {
    /// The kinds of files a save can be exported as.
    func exportQuestion(_ entry: SaveEntry, _ actions: PadActions) -> AppQuestion {
        var answers: [AppQuestion.Answer] = []
        if entry.original != nil { answers.append(.init(title: "Original from PS5", detail: "Encrypted, as your PS5 made it") { [weak self] in self?.export(entry, .original) }) }
        if entry.editable != nil { answers.append(.init(title: "Decrypted Files", detail: "With your edits, to open them on a computer") { [weak self] in self?.export(entry, .decrypted) }) }
        if entry.result != nil || entry.editable != nil { answers.append(.init(title: "Encrypted Save", detail: "With your edits, for a PS5") { actions.exportEncrypted(entry) }) }
        return AppQuestion(title: "Export \(entry.title)", answers: answers)
    }
}
