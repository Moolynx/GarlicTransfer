import SwiftUI
import GarlicCore

/// What is running, what waits and what is done, below the clock at the top.
@MainActor struct ActivityWindow: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @AppStorage("activityClearedAt") private var clearedAt = 0.0
    /// Finished saves that were taken off this list one by one.
    @AppStorage("activityRemoved") private var removed = ""
    @ObservedObject var model: Model
    @ObservedObject var progress: WorkProgressStore
    @ObservedObject var library: SaveLibraryStore
    @ObservedObject var cloud: CloudStore
    let look: PadLook
    /// Below its button. Without room beside it, it is a window of its own.
    let hangs: Bool
    let actions: PadActions
    let close: () -> Void
    @ScaledMetric(relativeTo: .callout) private var rowHeight: CGFloat = 61

    private struct Done: Identifiable {
        let id: String
        let gameID: String
        let title: String
        var problem = false
        let text: String
        let date: Date
        var bytes: Int64 = 0
        var item: UUID?
    }
    private var side: CGFloat { hangs ? 22 : 26 }

    // MARK: What is there

    /// Failed, or nobody knows what became of it. Somebody has to decide.
    private func troubled(_ item: WorkItem) -> Bool { [.failed, .lost].contains(item.state) || (item.state == .sending && !model.busy) }
    private func running(_ item: WorkItem) -> Bool { model.busy && model.running == item.operation && progress.step(item.leader ?? item.id) != nil }
    private func facts(_ item: WorkItem) -> (title: String, game: String) {
        let root = model.rootSave(item.id)
        if let save = model.librarySaves().first(where: { $0.root == root }) { return (model.title(of: save), save.gameID) }
        return (privacyMode ? "Save" : SaveInfo.tidy(item.slot), "imported")
    }
    private func verb(_ operation: GarlicCore.Operation) -> (now: String, past: String, plain: String) {
        switch operation {
        case .decrypt: return ("Decrypting", "Decrypted", "decrypt")
        case .encrypt: return ("Encrypting", "Encrypted", "encrypt")
        case .resign: return ("Re-signing", "Re-signed", "re-sign")
        }
    }
    private var finished: [Done] {
        let cleared = Date(timeIntervalSince1970: clearedAt), saves = model.librarySaves(), hidden = Set(removed.split(separator: "\n").map(String.init))
        let known = Dictionary(saves.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var list: [Done] = []
        for item in model.items where troubled(item) {
            let facts = facts(item)
            let words = item.state == .failed ? "Could not be \(verb(item.operation).past.lowercased())" : model.shown(item.trouble ?? model.words(for: item), privacy: privacyMode)
            list.append(Done(id: "failed-" + item.id.uuidString, gameID: facts.game, title: facts.title, problem: true, text: words, date: .distantFuture, item: item.id))
        }
        for item in model.items where item.isDone {
            guard let date = item.finished, date > cleared, let save = known[item.id] else { continue }
            list.append(Done(id: item.id.uuidString, gameID: save.gameID, title: model.title(of: save), text: verb(item.operation).past + " " + model.when(date, inside: true), date: date, bytes: save.bytes))
        }
        for save in saves {
            guard let date = library.uploaded(save.id), date > cleared else { continue }
            list.append(Done(id: "sent-" + save.id.uuidString, gameID: save.gameID, title: model.title(of: save), text: "Uploaded to PS5 " + model.when(date, inside: true), date: date, bytes: save.bytes))
        }
        for one in cloud.made where one.date > cleared {
            list.append(Done(id: "cloud-" + one.id.uuidString, gameID: one.game, title: privacyMode ? "Game" : GameTitles.name(one.game), text: "Backed up to cloud " + model.when(one.date, inside: true), date: one.date, bytes: one.bytes))
        }
        let away = Set(model.downloads.lazy.filter { $0.cloud == true }.map(\.id))
        for (key, group) in Dictionary(grouping: saves.filter { $0.kind == .original && $0.date > cleared }, by: { $0.session + $0.gameID }) {
            guard let first = group.first else { continue }
            list.append(Done(id: "got-" + key, gameID: first.gameID, title: first.game + ", " + (group.count == 1 ? "1 save" : "\(group.count) saves"), text: (away.contains(first.id) ? "Imported from cloud " : "Imported from PS5 ") + model.when(first.date, inside: true),
                             date: first.date, bytes: group.reduce(Int64(0)) { $0 + $1.bytes }))
        }
        return Array(list.filter { !hidden.contains($0.id) }.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }.prefix(80))
    }
    private func take(_ done: Done) {
        if let item = done.item { Task { await model.takeOut([item]) }; return }
        removed = (removed.split(separator: "\n").map(String.init).suffix(200) + [done.id]).joined(separator: "\n")
    }
    /// The same as clearing them, except that what comes later is a new list.
    private func clear() { clearedAt = Date().timeIntervalSince1970; removed = "" }

    // MARK: Rows

    private var line: some View { Rectangle().fill(look.line).frame(height: 1) }
    private func section(_ title: LocalizedStringKey, _ button: LocalizedStringKey?, _ action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let button { PillButton(title: button, look: look, style: .plain, action: action) }
        }.frame(minHeight: 46).overlay(alignment: .bottom) { line }
    }
    private func words(_ title: String, _ detail: String, trouble: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.callout.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
            Text(verbatim: detail).font(.footnote).foregroundStyle(trouble ? Tone.orange : Color.secondary).monospacedDigit().lineLimit(trouble ? 2 : 1)
        }.multilineTextAlignment(.leading)
    }
    private func cover(_ game: String) -> some View { CoverPicture(titleID: game, accent: look.accent, enabled: look.covers, width: 36, height: 45, picture: library.pictures[game]) }
    private var arrow: some View { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true) }
    private func remove(_ action: @escaping () -> Void) -> some View { Button(action: action) { Text("Remove") }.tint(Color(uiColor: .systemGray2)) }

    @ViewBuilder private func runningRow(_ item: WorkItem) -> some View {
        let facts = facts(item), job = item.leader ?? item.id
        VStack(spacing: 10) {
            Button { close(); actions.showWork() } label: {
                HStack(spacing: 14) {
                    cover(facts.game)
                    VStack(alignment: .leading, spacing: 5) {
                        words(verb(item.operation).now + " " + facts.title, progress.brief(job) ?? "Preparing")
                        ProgressView(value: min(1, max(0, progress.step(job)?.jobShare ?? 0))).tint(look.accent)
                    }
                    Spacer(minLength: 0)
                    arrow
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).hoverEffect(.highlight)
            HStack(spacing: 10) {
                PillButton(title: "Pause", look: look, wide: true) { model.pause() }
                RedButton(title: "Stop", wide: true) { close(); actions.ask(model.stopQuestion(item.operation)) }
            }
        }.padding(.vertical, 10).overlay(alignment: .bottom) { line }
    }
    private func waitingRow(_ item: WorkItem) -> some View {
        let facts = facts(item), can = model.canTakeOut(item)
        return HStack(spacing: 14) {
            cover(facts.game)
            words(facts.title, "Waiting to " + verb(item.operation).plain)
            Spacer(minLength: 0)
            if can { IconButton(symbol: "xmark", name: "Remove") { Task { await model.takeOut([item.id]) } }.padding(.trailing, -12) }
        }.frame(minHeight: rowHeight).overlay(alignment: .bottom) { line }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { if can { remove { Task { await model.takeOut([item.id]) } } } }
    }
    /// What the PS5 does. Its window has the rest.
    @ViewBuilder private var transfer: some View {
        if let bar = model.transferBar {
            Button { close(); actions.showTransfer() } label: {
                HStack(spacing: 14) {
                    Image(systemName: model.uploading ? "arrow.up.to.line" : "arrow.down.to.line").font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 36, height: 45)
                    words(bar.title, bar.detail)
                    Spacer(minLength: 0)
                    arrow
                }.frame(minHeight: rowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).hoverEffect(.highlight).overlay(alignment: .bottom) { line }
        }
    }
    /// A backup on its way to the cloud, or back.
    @ViewBuilder private var cloudRow: some View {
        if let job = cloud.job, !job.isOver {
            VStack(spacing: 10) {
                Button { close(); actions.showCloudJob() } label: {
                    HStack(spacing: 14) {
                        cover(job.game)
                        VStack(alignment: .leading, spacing: 5) {
                            words((job.kind == .backUp ? "Backing up " : "Importing ") + (privacyMode ? "a game" : GameTitles.name(job.game)), cloud.figures { model.size($0) })
                            ProgressView(value: cloud.fraction).tint(look.accent)
                        }
                        Spacer(minLength: 0)
                        arrow
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).hoverEffect(.highlight)
                RedButton(title: "Stop", wide: true) { cloud.stop() }
            }.padding(.vertical, 10).overlay(alignment: .bottom) { line }
        }
    }
    private func doneRow(_ done: Done) -> some View {
        let item = done.item.flatMap { id in model.items.first { $0.id == id } }, opens = !done.problem && done.gameID != "imported"
        return HStack(spacing: 14) {
            Button { close(); actions.go(.game(done.gameID)) } label: {
                HStack(spacing: 14) {
                    cover(done.gameID)
                    words(done.title, done.text, trouble: done.problem)
                    Spacer(minLength: 0)
                    if done.bytes > 0 { Text(verbatim: model.size(done.bytes)).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).allowsHitTesting(opens)
            if let item {
                if model.canSendAgain(item) { PillButton(title: item.state == .failed ? "Try Again" : "Upload Again", look: look, style: .plain) { model.sendAgain(item.id) }.fixedSize() }
                if model.canTakeOut(item) { IconButton(symbol: "xmark", name: "Remove") { take(done) }.padding(.trailing, -12) }
            }
        }.frame(minHeight: rowHeight).overlay(alignment: .bottom) { line }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { if item.map(model.canTakeOut) ?? true { remove { take(done) } } }
    }

    // MARK: The window

    var body: some View {
        let open = model.items.filter { !$0.isDone && !troubled($0) }, runs = open.filter(running), waits = open.filter { !running($0) }, finished = finished
        let moving = model.transferring, going = open.first?.operation
        let height = 178 + (moving ? rowHeight : 0) + CGFloat(runs.count + (cloud.isBusy ? 1 : 0)) * 125 + CGFloat(waits.count + max(1, finished.count)) * rowHeight + (open.isEmpty && !moving && !cloud.isBusy ? rowHeight : 0) + (model.restingWork == nil ? 0 : 56)
        VStack(spacing: 0) {
            if !hangs { WindowTitle(title: "Activity", close: close) { EmptyView() } }
            List {
                Group {
                    section("Now", waits.contains(where: model.canTakeOut) ? "Clear Waiting" : nil) { Task { await model.takeOut(Set(waits.filter(model.canTakeOut).map(\.id))) } }
                    if moving { transfer }
                    cloudRow
                    ForEach(runs) { runningRow($0) }
                    ForEach(waits) { waitingRow($0) }
                    if let going, !model.busy, model.restingWork != nil {
                        PillButton(title: model.restingWork?.paused == true ? "Resume" : "Start", look: look, wide: true) { model.start(going) }.disabled(!model.signedIn || model.consoleBusy).padding(.vertical, 5)
                    }
                    if open.isEmpty, !moving, !cloud.isBusy {
                        Text(LocalizedStringKey(model.busy ? model.status : "Nothing is running.")).font(.subheadline).foregroundStyle(.secondary).frame(minHeight: rowHeight)
                    }
                    section("Finished", finished.contains { !$0.problem } ? "Clear" : nil, clear).padding(.top, 10)
                    ForEach(finished) { doneRow($0) }
                    if finished.isEmpty { Text("Finished work is listed here.").font(.subheadline).foregroundStyle(.secondary).frame(minHeight: rowHeight) }
                }.plainRow(side)
            }.modifier(PlainRows()).scrollBounceBehavior(.basedOnSize)
            PillButton(title: "Show Log", look: look, height: ButtonHeight.main, wide: true) { close(); actions.go(.log) }.padding(.horizontal, side).padding(.top, 14).padding(.bottom, hangs ? 20 : 22)
        }
        .padding(.top, hangs ? 10 : 0)
        .frame(width: hangs ? 420 : nil, height: hangs ? min(660, height) : nil)
        .background { if !hangs { look.raised.ignoresSafeArea() } }
    }
}

/// The clock at the top of the pages, with the activity below it.
struct ActivityButton: View {
    @ObservedObject var model: Model
    let look: PadLook
    let actions: PadActions
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        IconButton(symbol: "clock", name: "Activity", background: actions.activity.wrappedValue ? look.soft : nil) { actions.activity.wrappedValue = true }
            .popover(isPresented: actions.activity, arrowEdge: .top) {
                ActivityWindow(model: model, progress: model.workProgress, library: model.library, cloud: model.cloud, look: look, hangs: width == .regular, actions: actions) { actions.activity.wrappedValue = false }
                    .presentationBackground(look.raised)
            }
    }
}
