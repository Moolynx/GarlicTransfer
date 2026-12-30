import SwiftUI
import GarlicCore

/// What is known about the PS5, in words.
@MainActor private struct ConsoleState {
    let found: Bool
    let paired: Bool
    let searching: Bool
    /// It waits for somebody to pick games, or to let it go.
    let connected: Bool
    /// Low Power Mode, so nobody searched for it.
    let resting: Bool
    private let accent: Color

    init(_ model: Model, _ look: PadLook) {
        found = model.selectedConsole != nil
        paired = model.isPaired
        searching = model.searching
        connected = model.consoleWaits
        accent = look.accent
        resting = model.selectedConsole == nil && !model.searching && model.lowPower
    }
    var ready: Bool { found && paired }
    var dot: Color { connected ? accent : ready ? Tone.green : Tone.orange }
    /// The few words at the top of the pages.
    var short: LocalizedStringKey {
        if connected { return "PS5 connected" }
        if resting { return "Find PS5" }
        if !found { return searching ? "Searching…" : "PS5 is off" }
        return paired ? "PS5 ready" : "Pair PS5"
    }
    static let words: [LocalizedStringKey] = ["Searching…", "PS5 is off", "PS5 ready", "Pair PS5", "Find PS5"]
    var detail: LocalizedStringKey {
        if connected { return "Still connected. Disconnect it to play." }
        if resting { return "Not searched, to save the battery" }
        if !found { return searching ? "Searching your network" : "Not found on your network" }
        return paired ? "Paired, on the same network" : "Found, not paired yet"
    }
}

/// The PS5 at the top of the pages. Tapping it opens the dashboard just below.
@MainActor struct DashboardButton: View {
    @ObservedObject var model: Model
    let look: PadLook
    /// Only the console and its light.
    let short: Bool
    let actions: PadActions
    @Environment(\.horizontalSizeClass) private var width

    private func label(_ state: ConsoleState) -> some View {
        HStack(spacing: 8) {
            ConsoleIcon(light: state.dot, ground: look.soft)
            if !short {
                // As wide as the longest words, so nothing beside it moves when they change.
                ZStack(alignment: .leading) {
                    ForEach(ConsoleState.words.indices, id: \.self) { Text(ConsoleState.words[$0]).hidden() }
                    Text(state.short)
                }.font(.subheadline.weight(.medium)).lineLimit(1)
            }
        }
        .foregroundStyle(Color.primary).padding(.leading, short ? 0 : 14).padding(.trailing, short ? 0 : 16).frame(minWidth: 46, minHeight: ButtonHeight.normal)
        .background(Capsule().fill(look.soft)).contentShape(Capsule())
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(state.short))
    }
    var body: some View {
        Button { actions.dashboard.wrappedValue = true } label: { label(ConsoleState(model, look)) }
            .buttonStyle(.plain).hoverEffect(.highlight).accessibilityHint(Text("Opens the PS5 status")).fixedSize()
            // Without room beside it, the system shows it as a window.
            .popover(isPresented: actions.dashboard, arrowEdge: .top) {
                DashboardWindow(model: model, look: look, hangs: width == .regular, pair: { actions.go(.console) }, signIn: actions.signIn, check: actions.checkSetup, ask: actions.ask) { actions.dashboard.wrappedValue = false }
                    .presentationBackground(look.raised)
            }
    }
}

/// The PS5, GarlicSaves and its queue at a glance.
@MainActor struct DashboardWindow: View {
    @ObservedObject var model: Model
    let look: PadLook
    /// Below its button, with an arrow. A tap beside it closes it.
    let hangs: Bool
    let pair: () -> Void
    let signIn: () -> Void
    let check: () -> Void
    let ask: (AppQuestion) -> Void
    let close: () -> Void
    @ObservedObject private var cloud: CloudStore
    @State private var height: CGFloat = 560
    @AppStorage("privacyMode") private var privacyMode = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase

    init(model: Model, look: PadLook, hangs: Bool, pair: @escaping () -> Void, signIn: @escaping () -> Void, check: @escaping () -> Void, ask: @escaping (AppQuestion) -> Void, close: @escaping () -> Void) {
        self.model = model
        self.look = look
        self.hangs = hangs
        self.pair = pair
        self.signIn = signIn
        self.check = check
        self.ask = ask
        self.close = close
        cloud = model.cloud
    }

    // MARK: Keeping the numbers fresh

    /// Asks again every 30 seconds for as long as the window is in front.
    private func keepFresh() async {
        guard scenePhase == .active else { return }
        Task {
            await model.checkAccount()
            await model.cloud.checkSpace(age: 600)
        }
        while !Task.isCancelled {
            await model.refreshNumbers()
            do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
        }
    }
    private func lookAgain() {
        model.search(.again)
        Task { await model.refreshNumbers(force: true) }
    }
    private func pulled() async {
        if model.selectedConsole == nil { model.search(.again) }
        // In a task of its own: redrawing the window can end the one that belongs to the pull.
        let work = Task { await model.refreshNumbers(force: true) }
        await work.value
    }

    // MARK: PS5

    private var consoleName: String {
        guard let console = model.selectedConsole else { return "PlayStation 5" }
        return PS5Name.shown(console.name, privacy: privacyMode)
    }
    @ViewBuilder private func consoleRow(_ state: ConsoleState) -> some View {
        if state.connected {
            VStack(spacing: 6) {
                StateRow(dot: state.dot, name: consoleName, detail: state.detail, stacked: false) { EmptyView() }
                RedButton(title: "Disconnect from PS5", wide: true) { close(); ask(model.disconnectQuestion) }
            }.padding(.bottom, 14)
        } else { found(state) }
    }
    private func found(_ state: ConsoleState) -> some View {
        StateRow(dot: state.dot, name: consoleName, detail: state.detail, stacked: typeSize.isAccessibilitySize) {
            if state.found, !state.paired {
                PillButton(title: "Pair", look: look, style: .plain) {
                    close()
                    pair()
                }
            } else { PillButton(title: "Search Again", look: look, style: .plain) { lookAgain() }.disabled(!model.canManageConsoles) }
        }
    }

    // MARK: GarlicSaves

    /// Whether the queue this account is in has more jobs than the PS5s there can keep up with.
    private func busy(_ numbers: GarlicNumbers) -> Bool {
        guard model.hasPriority, let waiting = numbers.priorityWaiting else { return model.crowded }
        return waiting * 2 >= numbers.workers
    }
    private var service: (dot: Color, detail: LocalizedStringKey) {
        let good = Tone.green, trouble = Tone.orange
        if !model.signedIn { return (trouble, model.accountState == .refused ? "Sign in again" : "Not signed in") }
        if model.numbersFailed { return (trouble, model.numbers == nil ? "Not answering" : "Not answering, showing the last numbers") }
        guard let numbers = model.numbers, numbers.isFresh() else { return (Color.secondary, model.askingNumbers ? "Checking…" : "No recent numbers") }
        if numbers.workers == 0 { return (trouble, "No workers online, jobs have to wait") }
        if model.keyObstacle != nil { return (trouble, "Free queue closed") }
        if model.queueObstacle != nil { return (trouble, "Free queue full") }
        return busy(numbers) ? (trouble, "Busy, jobs may take longer") : (good, "Running normally")
    }
    /// The days and the room that are left, and whether one of them needs attention.
    private var left: (words: String, warns: Bool)? {
        guard let account = model.garlicAccount, account.hasPriority() else { return nil }
        let words = PriorityWords(account), space = cloud.space
        let parts = [words.state == "Active" ? nil : words.state, space.map { $0.left == 0 ? "cloud full" : "cloud \($0.inWords) used" }].compactMap { $0 }
        return parts.isEmpty ? nil : (parts.joined(separator: ", "), words.warns || space?.isTight == true)
    }
    private func leftWords(_ left: (words: String, warns: Bool)) -> some View {
        HStack(spacing: 5) {
            if left.warns { Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true) }
            Text(verbatim: left.words).lineLimit(1)
        }.font(.footnote).foregroundStyle(left.warns ? Tone.orange : Color.primary)
    }
    private func servicePlan(_ state: (dot: Color, detail: LocalizedStringKey)) -> some View {
        let detail = Text(state.detail).font(.footnote).foregroundStyle(Color.secondary)
        return Button { close(); signIn() } label: {
            HStack(alignment: .top, spacing: 13) {
                Circle().fill(state.dot).frame(width: 8, height: 8).padding(.top, 9)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 13) {
                        Text(verbatim: "GarlicSaves").font(.callout.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(LocalizedStringKey(model.garlicSavesSummary)).font(.footnote).lineLimit(1).fixedSize()
                            .padding(.horizontal, 10).frame(minHeight: 26).background(Capsule().fill(look.soft))
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 12).accessibilityHidden(true)
                    }
                    if let left {
                        // Below each other when both do not fit in one line.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 13) {
                                detail.lineLimit(1)
                                Spacer(minLength: 0)
                                leftWords(left).fixedSize()
                                Color.clear.frame(width: 12, height: 1)
                            }
                            VStack(alignment: .leading, spacing: 4) { detail; leftWords(left) }
                        }
                    } else { detail.fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 10).frame(minHeight: 60).contentShape(Rectangle()).accessibilityElement(children: .combine)
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityHint(Text("Opens the GarlicSaves settings"))
    }
    @ViewBuilder private var serviceRow: some View {
        let state = service
        if model.signedIn { servicePlan(state) } else {
            StateRow(dot: state.dot, name: "GarlicSaves", detail: state.detail, stacked: typeSize.isAccessibilitySize) {
                PillButton(title: "Sign In", look: look, style: .plain) { close(); signIn() }
            }
        }
    }

    // MARK: Numbers

    private func figure(_ value: String?, _ name: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: value ?? "–").font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1)
                .foregroundStyle(model.numbersFailed ? Color.secondary : Color.primary)
                .accessibilityLabel(Text(verbatim: value ?? "Not known"))
            Text(name).font(.footnote).foregroundStyle(Color.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
    private func pair<One: View, Two: View>(_ one: One, _ two: Two) -> some View {
        HStack(alignment: .top, spacing: 0) {
            one
            Rectangle().fill(look.line).frame(width: 1)
            two.padding(.leading, 20)
        }.fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private var figures: some View {
        let waiting = figure(model.numbers?.priorityWaiting?.formatted(), "Priority jobs waiting")
        let running = figure(model.numbers?.priorityRunning?.formatted(), "Priority jobs running")
        let workers = figure(model.numbers?.workers.formatted(), "Workers online")
        let share = figure(model.numbers?.all.flatMap(DashboardWords.success), "Jobs that succeed")
        if typeSize.isAccessibilitySize {
            VStack(spacing: 0) { waiting; line; running; line; workers; line; share }
        } else {
            VStack(spacing: 0) { pair(waiting, running); line; pair(workers, share) }
        }
    }

    // MARK: Window

    private var line: some View { Rectangle().fill(look.line).frame(height: 1) }

    private var updated: some View {
        TimelineView(.periodic(from: Date(), by: 10)) { context in
            Text(verbatim: DashboardWords.updated(
                model.numbers?.date, now: context.date, loading: model.askingNumbers, old: model.numbersFailed))
        }
        .font(.footnote).foregroundStyle(Color.secondary).frame(maxWidth: .infinity)
    }
    private var footer: some View {
        VStack(spacing: 14) {
            PillButton(title: "Check My Setup", look: look, wide: true) {
                close()
                check()
            }
            updated
        }.padding(.top, 16).padding(.bottom, 10)
    }
    private var content: some View {
        let state = ConsoleState(model, look)
        let jobs = DashboardWords.largest(model.numbers?.kinds ?? [])
        return VStack(alignment: .leading, spacing: 0) {
            consoleRow(state)
            line
            serviceRow
            line
            figures
            line
            if !jobs.isEmpty {
                JobBars(jobs: jobs)
                line
            }
            footer
        }
    }
    var body: some View {
        Group {
            if hangs {
                ScrollView {
                    content.padding(.horizontal, 22).padding(.vertical, 8)
                        .onGeometryChange(for: CGFloat.self) { space in space.size.height } action: { value in height = value }
                }.frame(width: 420, height: min(640, height)).scrollBounceBehavior(.basedOnSize)
            } else {
                VStack(spacing: 0) {
                    WindowTitle(title: "PS5 Status", close: close) { EmptyView() }
                    ScrollView {
                        content.padding(.horizontal, 26).padding(.bottom, 16)
                    }.refreshable { await pulled() }
                }.background(look.raised.ignoresSafeArea())
            }
        }.task(id: scenePhase) { await keepFresh() }
    }
}

/// A dot, a name, how it is doing, and what can be done about it.
private struct StateRow<End: View>: View {
    let dot: Color
    let name: String
    let detail: LocalizedStringKey
    let stacked: Bool
    @ViewBuilder let end: () -> End

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: name).font(.callout.weight(.medium)).lineLimit(1)
            Text(detail).font(.footnote).foregroundStyle(Color.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        RoomStack(narrow: stacked, below: 4, beside: 13) {
            HStack(spacing: 13) {
                Circle().fill(dot).frame(width: 8, height: 8)
                words
            }.accessibilityElement(children: .combine)
            end()
        }.padding(.vertical, 8).frame(minHeight: 60)
    }
}

/// How many jobs of each type GarlicSaves has had, the largest first.
private struct JobBars: View {
    let jobs: [GarlicNumbers.Work]
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var nameWidth: CGFloat = 104
    @ScaledMetric(relativeTo: .footnote) private var countWidth: CGFloat = 60

    private func bar(_ job: GarlicNumbers.Work) -> some View {
        let most = Double(max(1, jobs.first?.total ?? 1))
        return ShareBar(share: CGFloat(Double(job.total) / most))
            .fill(Color.primary.opacity(0.62)).frame(height: 8).accessibilityHidden(true)
    }
    private func name(_ job: GarlicNumbers.Work) -> some View {
        Text(verbatim: DashboardWords.job(job.name)).lineLimit(1).minimumScaleFactor(0.8)
    }
    private func count(_ job: GarlicNumbers.Work) -> some View {
        Text(verbatim: job.total.formatted()).foregroundStyle(Color.secondary).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.7).accessibilityLabel(Text(verbatim: job.total.formatted() + " jobs"))
    }
    private func row(_ job: GarlicNumbers.Work) -> some View {
        HStack(spacing: 10) {
            name(job).frame(width: nameWidth, alignment: .leading)
            bar(job)
            count(job).frame(width: countWidth, alignment: .trailing)
        }.frame(minHeight: 28)
    }
    /// With very large text the bar gets a line of its own.
    private func tallRow(_ job: GarlicNumbers.Work) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                name(job)
                Spacer(minLength: 0)
                count(job)
            }
            bar(job)
        }.padding(.vertical, 6)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Jobs by Type").font(.footnote.weight(.medium)).foregroundStyle(Color.secondary)
                .accessibilityAddTraits(.isHeader).padding(.bottom, 8)
            ForEach(jobs) { job in
                Group {
                    if typeSize >= .xxLarge { tallRow(job) } else { row(job) }
                }.accessibilityElement(children: .combine)
            }
        }.font(.footnote).padding(.top, 14).padding(.bottom, 10)
    }
}

/// A bar that is flat where it starts and round where it ends.
private struct ShareBar: Shape {
    /// From 0 to 1.
    let share: CGFloat

    func path(in rect: CGRect) -> Path {
        let width: CGFloat = min(rect.width, max(3, rect.width * share))
        let bar = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        let round: CGFloat = min(4, width / 2)
        return UnevenRoundedRectangle(bottomTrailingRadius: round, topTrailingRadius: round).path(in: bar)
    }
}

/// The numbers of GarlicSaves put into words.
private enum DashboardWords {
    static func job(_ type: String) -> String {
        switch type {
        case "ppr_derive": return "Transfer keys"
        case "resign": return "Re-sign"
        default:
            let words = type.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
    }
    /// The four types with the most jobs. The rest are too few to see in a bar.
    static func largest(_ jobs: [GarlicNumbers.Work]) -> [GarlicNumbers.Work] {
        let used = jobs.filter { $0.total > 0 }
        return Array(used.sorted { $0.total > $1.total }.prefix(4))
    }
    /// Of the jobs that came to an end, how many went well. Rounded down, as GarlicSaves does.
    static func success(_ all: GarlicNumbers.Work) -> String? {
        all.success.map { (($0 * 1000).rounded(.down) / 1000).formatted(.percent.precision(.fractionLength(1))) }
    }
    static func updated(_ time: Date?, now: Date, loading: Bool, old: Bool) -> String {
        guard let time else { return loading ? "Loading the numbers…" : "No numbers yet" }
        return (old ? "Last updated " : "Updated ") + ago(now.timeIntervalSince(time))
    }
    static func ago(_ seconds: TimeInterval) -> String {
        guard seconds >= 10 else { return "just now" }
        if seconds < 60 { return "\(Int(seconds / 10) * 10) seconds ago" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        let hours = Int(min(seconds, 100_000_000) / 3600)
        if hours < 24 { return hours == 1 ? "1 hour ago" : "\(hours) hours ago" }
        return hours < 48 ? "1 day ago" : "\(hours / 24) days ago"
    }
}
