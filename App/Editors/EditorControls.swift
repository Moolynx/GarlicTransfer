import SwiftUI
import GarlicCore

/// Where somebody is on the page of an editor, and what they looked for.
@MainActor final class EditorPlace: ObservableObject {
    /// Pages inside a group: a long list, or one row with everything in it.
    enum Stop: Hashable {
        case long(EditorSession.Table, String)
        case row(EditorSession.Table, EditorValue, String)
        var title: String { switch self { case .long(_, let title), .row(_, _, let title): return title } }
    }
    struct Order: Equatable { var by = ""; var turned = false }
    @Published var group = ""
    @Published var path: [Stop] = []
    @Published var search: [String: String] = [:]
    @Published var order: [String: Order] = [:]
    /// The rows of a tree that are open, by table. Nil as long as nobody touched it.
    @Published var open: [String: Set<EditorValue>] = [:]
    @Published private var ticks: [String: Bool] = [:]

    private func key(_ info: EditorInfo?, _ filter: EditorInfo.Filter) -> String { "editorFilter|" + (info?.name ?? "") + "|" + filter.tag }
    func shows(_ filter: EditorInfo.Filter, _ info: EditorInfo?) -> Bool {
        let key = key(info, filter)
        return ticks[key] ?? UserDefaults.standard.object(forKey: key) as? Bool ?? filter.on ?? true
    }
    /// The choice stays for the next time.
    func set(_ filter: EditorInfo.Filter, _ info: EditorInfo?, _ on: Bool) {
        ticks[key(info, filter)] = on
        UserDefaults.standard.set(on, forKey: key(info, filter))
    }
    /// The tags of everything that is not shown right now.
    func hidden(_ info: EditorInfo?) -> Set<String> { Set((info?.filters ?? []).filter { !shows($0, info) }.map(\.tag)) }
    func searching(_ key: String) -> Binding<String> { Binding(get: { self.search[key] ?? "" }, set: { self.search[key] = $0 }) }
}

/// What every part of the page needs.
struct EditorKit {
    let session: EditorSession
    let place: EditorPlace
    let look: PadLook
    let wide: Bool
    let ask: (AppQuestion) -> Void

    /// Says what can go wrong, once for each file.
    @MainActor func careful(_ warning: String?, _ key: String, _ title: String, _ go: @escaping @MainActor () -> Void) {
        guard let warning, !warning.isEmpty, !session.accepted.contains(key) else { return go() }
        ask(AppQuestion(title: title, message: warning, answers: [.init(title: "Continue") { session.accepted.insert(key); go() }]))
    }
    /// An entry of a list that a filter hides.
    @MainActor func isHidden(_ entry: EditorSheet.Entry, _ list: String?, _ tags: Set<String>) -> Bool {
        if let tag = entry.tag, tags.contains(tag) { return true }
        guard let list else { return false }
        return (session.info?.filters ?? []).contains { $0.script == true && tags.contains($0.tag) && session.tagged($0.tag, list).contains(entry.value) }
    }
    /// The filters that have something to do in these entries.
    @MainActor func filters(_ entries: [EditorSheet.Entry], _ list: String?) -> [EditorInfo.Filter] {
        let tags = Set(entries.compactMap(\.tag))
        return (session.info?.filters ?? []).filter { filter in tags.contains(filter.tag) || filter.script == true && list.map { !session.tagged(filter.tag, $0).isEmpty } == true }
    }
}
struct EditorDivider: View {
    let look: PadLook
    var body: some View { Rectangle().fill(look.line).frame(height: 1) }
}
/// The name of something and a line about it.
struct EditorWords: View {
    let name: String
    var detail = ""
    /// Something to look out for, in orange.
    var note: String?
    var beta = false
    let look: PadLook
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(verbatim: name).font(.callout.weight(.medium))
                if beta { Text("Beta").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(look.soft)) }
            }
            if !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
            if let note { Text(verbatim: note).font(.footnote).foregroundStyle(Tone.orange) }
        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Numbers

/// A number that can be typed. It says when it was refused by staying red.
struct EditorNumberField: View {
    let words: String
    let name: String
    let changed: Bool
    var width: CGFloat = 104
    let look: PadLook
    /// Called when somebody begins to type.
    var begin: () -> Void = {}
    let commit: (EditorValue, Double) async -> Bool
    @State private var typing = false
    @State private var text = ""
    @State private var wrong = false
    @FocusState private var focus: Bool

    private var plain: String {
        words.filter { $0.isNumber || $0 == "-" || String($0) == (Locale.current.decimalSeparator ?? ".") }
    }
    /// 12,450 and 12.450 are the same number, whatever the iPad uses.
    static func read(_ text: String) -> (EditorValue, Double)? {
        let point = Locale.current.decimalSeparator ?? "."
        var clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: Locale.current.groupingSeparator ?? ",", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "\u{A0}", with: "")
        if point != "." { clean = clean.replacingOccurrences(of: point, with: ".") }
        if let whole = Int64(clean) { return (.whole(whole), Double(whole)) }
        guard let number = Double(clean), number.isFinite else { return nil }
        return clean.contains(".") || clean.lowercased().contains("e") ? (.number(number), number) : (.text(clean), number)
    }
    private func finish() {
        guard typing else { return }
        guard text != plain else { typing = false; return }
        guard let value = Self.read(text) else { wrong = true; return }
        Task { if await commit(value.0, value.1) { typing = false; wrong = false } else { wrong = true } }
    }
    var body: some View {
        ZStack {
            if typing {
                TextField("", text: $text).focused($focus).multilineTextAlignment(.center).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().submitLabel(.done)
                    .foregroundStyle(wrong ? Tone.red : Color.primary).onSubmit(finish)
                    .onChange(of: focus) { _, now in if !now { if wrong { typing = false; wrong = false } else { finish() } } }
                    .onChange(of: text) { _, _ in wrong = false }
            } else {
                Text(verbatim: words).foregroundStyle(changed ? look.accent : Color.primary).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .font(.subheadline.weight(.medium)).monospacedDigit().padding(.horizontal, 10).frame(width: width, height: 40)
        .background(RoundedRectangle(cornerRadius: Corner.small + 2).fill(look.soft))
        .overlay { if typing { RoundedRectangle(cornerRadius: Corner.small + 2).strokeBorder(wrong ? Tone.red : Color.secondary, lineWidth: 1) } }
        .contentShape(Rectangle())
        .onTapGesture { guard !typing else { return }; text = plain; wrong = false; typing = true; begin(); DispatchQueue.main.async { focus = true } }
        .accessibilityElement(children: typing ? .contain : .ignore).accessibilityLabel(Text(verbatim: name)).accessibilityValue(Text(verbatim: words)).accessibilityAddTraits(.isButton)
    }
}

/// One value of the save with the control for it. The same for a value of its own and for one in a row.
struct EditorValueControl: View {
    let kit: EditorKit
    @ObservedObject var session: EditorSession
    let path: [String]
    /// The row of a table it is in.
    var row: EditorValue?
    let control: EditorSheet.Control
    let value: EditorValue?
    var shown: String?
    /// In a row there is only room for the field.
    var small = false
    @State private var drag: Double?
    @State private var picking = false
    @State private var picked: EditorSheet.Entry?
    @State private var limits: EditorSheet.Limits?

    init(kit: EditorKit, path: [String], row: EditorValue? = nil, control: EditorSheet.Control, value: EditorValue?, shown: String? = nil, small: Bool = false) {
        self.kit = kit
        session = kit.session
        self.path = path
        self.row = row
        self.control = control
        self.value = value
        self.shown = shown
        self.small = small
    }
    private var look: PadLook { kit.look }
    private var changed: Bool { session.isChanged(path, row, value) }
    private func set(_ value: EditorValue) { kit.careful(control.warning, path.joined(separator: "/"), control.name) { Task { await session.change("set", path, row: row, value: value) } } }

    // MARK: Number

    private var known: EditorSheet.Limits? { control.limits ?? limits }
    private func unit(_ text: String) -> String { control.kind == "number" && control.unit != nil ? text + " " + (control.unit ?? "") : text }
    /// A range somebody can hit with a finger gets a slider.
    private var range: ClosedRange<Double>? {
        guard !small, control.look != "field", let known, let now = value?.double else { return nil }
        let least = (known.usual?.first ?? known.min)?.double, most = (known.usual?.last ?? known.max)?.double
        guard let least, let most, most > least, control.look == "slider" || (most - least) / (control.step ?? 1) <= 1000, now >= least, now <= most else { return nil }
        return least...most
    }
    private func number(_ value: Double) -> EditorValue {
        let step = control.step ?? 1
        return step == step.rounded() && value == value.rounded() ? .whole(Int64(value)) : .number((value / step).rounded() * step)
    }
    private func type(_ value: EditorValue, _ number: Double) async -> Bool {
        if limits == nil, control.limits == nil, let row { limits = await session.cell(path, row)?.limits }
        guard await session.change("set", path, row: row, value: value) else { return false }
        session.note(path, row, known, number)
        return true
    }
    private var number: some View {
        HStack(spacing: 14) {
            if let range {
                Slider(value: Binding(get: { drag ?? value?.double ?? range.lowerBound }, set: { drag = $0 }), in: range, step: min(control.step ?? 1, range.upperBound - range.lowerBound)) { moving in
                    guard !moving, let to = drag else { return }
                    kit.careful(control.warning, path.joined(separator: "/"), control.name) {
                        Task { if await session.change("set", path, row: row, value: number(to)) { session.note(path, row, known, to) }; drag = nil }
                    }
                }.tint(look.button).frame(minWidth: 120).accessibilityLabel(Text(verbatim: control.name))
            }
            EditorNumberField(words: unit((drag.map(number) ?? value ?? .none).words), name: control.name, changed: changed || drag != nil, width: small ? 92 : 112, look: look, begin: { if let warning = control.warning, !session.accepted.contains(path.joined(separator: "/")) { kit.careful(warning, path.joined(separator: "/"), control.name) {} } }, commit: type)
        }
    }

    // MARK: Choice

    private var choice: some View {
        Button { picking = true } label: {
            HStack(spacing: 8) {
                Text(verbatim: shown ?? control.shown ?? "Unknown" + (value.map { ", " + $0.words } ?? "")).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.tail).foregroundStyle(changed ? look.accent : Color.primary)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.padding(.horizontal, 14).frame(maxWidth: small ? 168 : 280, minHeight: 40).background(Capsule().fill(look.soft)).contentShape(Capsule())
        }
        .buttonStyle(.plain).hoverEffect(.highlight).accessibilityLabel(Text(verbatim: control.name)).accessibilityValue(Text(verbatim: shown ?? control.shown ?? ""))
        .popover(isPresented: $picking) {
            EditorPicker(kit: kit, title: control.name, list: control.list, options: control.options, now: value, load: row.map { row in { await session.cell(path, row)?.options } }) { entry in picked = entry; picking = false }
                .onDisappear {
                    guard let entry = picked else { return }
                    picked = nil
                    kit.careful(entry.warning, path.joined(separator: "/") + "|" + entry.value.words, entry.name) { set(entry.value) }
                }
        }
    }

    // MARK: Text and time

    /// How many of its unit are a second.
    private var ticks: Double { switch control.unit { case "milliseconds": return 1000; case "minutes": return 1.0 / 60; case "frames": return 60; default: return 1 } }
    private var time: some View {
        let seconds = Int(((value?.double ?? 0) / ticks).rounded(.down))
        func part(_ words: LocalizedStringKey, _ now: Int, _ make: @escaping (Int) -> Int) -> some View {
            HStack(spacing: 7) {
                EditorNumberField(words: String(now), name: control.name, changed: changed, width: 66, look: look) { _, number in
                    guard number >= 0, number == number.rounded(), number < 1_000_000 else { return false }
                    let all = Double(make(Int(number))) * ticks
                    return await session.change("set", path, row: row, value: .whole(Int64(all.rounded())))
                }
                Text(words).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        return HStack(spacing: 12) {
            part("h", seconds / 3600) { $0 * 3600 + seconds % 3600 }
            part("min", seconds % 3600 / 60) { seconds / 3600 * 3600 + $0 * 60 + seconds % 60 }
        }.fixedSize()
    }

    var body: some View {
        switch control.kind {
        case "switch":
            Toggle(isOn: Binding(get: { value?.isOn ?? false }, set: { set(.yes($0)) })) { Text(verbatim: control.name) }.labelsHidden().tint(look.button)
        case "number": number
        case "choice": choice
        case "text": EditorTextField(control: control, value: value?.words ?? "", changed: changed, look: look, width: small ? 168 : 260) { text in await session.change("set", path, row: row, value: .text(text)) }
        case "time": time
        case "info": Text(verbatim: value?.words ?? "–").font(.subheadline).monospacedDigit().foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing).textSelection(.enabled)
        default: Text("Needs a newer version of the app").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
struct EditorTextField: View {
    let control: EditorSheet.Control
    let value: String
    let changed: Bool
    let look: PadLook
    let width: CGFloat
    let commit: (String) async -> Bool
    @State private var text = ""
    @State private var wrong = false
    @FocusState private var focus: Bool
    private func fits(_ text: String) -> Bool {
        if let bytes = control.bytes, text.utf8.count > bytes { return false }
        return control.pattern.map { text.range(of: "^(?:" + $0 + ")$", options: .regularExpression) != nil } ?? true
    }
    private func finish() {
        guard text != value else { return }
        guard fits(text) else { wrong = true; return }
        Task { wrong = !(await commit(text)) }
    }
    var body: some View {
        TextField(text: $text) { Text(verbatim: control.name) }.focused($focus).font(.subheadline.weight(.medium)).autocorrectionDisabled().submitLabel(.done).onSubmit(finish)
            .foregroundStyle(wrong ? Tone.red : changed ? look.accent : Color.primary).padding(.horizontal, 14).frame(width: width, height: 40)
            .background(RoundedRectangle(cornerRadius: Corner.small + 2).fill(look.soft))
            .onAppear { text = value }.onChange(of: value) { _, now in text = now; wrong = false }.onChange(of: text) { _, _ in wrong = false }
            .onChange(of: focus) { _, now in if !now { if wrong { text = value; wrong = false } else { finish() } } }
    }
}

// MARK: Lists

/// Ticks for what a list shows besides the usual.
struct EditorFilterMenu: View {
    let filters: [EditorInfo.Filter]
    let info: EditorInfo?
    @ObservedObject var place: EditorPlace
    let look: PadLook
    var body: some View {
        if !filters.isEmpty {
            Menu {
                ForEach(filters) { filter in Toggle(isOn: Binding(get: { place.shows(filter, info) }, set: { place.set(filter, info, $0) })) { Text(verbatim: filter.name) } }
            } label: { EditorTool(name: "Filters", look: look) }.menuActionDismissBehavior(.disabled)
        }
    }
}
struct EditorTool: View {
    let name: LocalizedStringKey
    let look: PadLook
    var body: some View {
        HStack(spacing: 7) {
            Text(name).font(.footnote.weight(.medium)).foregroundStyle(Color.primary)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.secondary).accessibilityHidden(true)
        }.lineLimit(1).fixedSize().padding(.horizontal, 14).frame(minHeight: 40).background(Capsule().fill(look.soft)).contentShape(Capsule())
    }
}
/// A search field inside a card.
struct EditorSearch: View {
    let hint: LocalizedStringKey
    @Binding var text: String
    let look: PadLook
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(hint, text: $text).font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled()
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(Text("Clear search")) }
        }.padding(.horizontal, 14).frame(minWidth: 120, minHeight: 40).background(Capsule().fill(look.soft))
    }
}
/// Picks one entry of a list, with a search field when it is long.
struct EditorPicker: View {
    let kit: EditorKit
    let title: String
    let list: String?
    let options: [EditorSheet.Entry]?
    let now: EditorValue?
    /// Choices that depend on the row come later.
    var load: (() async -> [EditorSheet.Entry]?)?
    let choose: (EditorSheet.Entry) -> Void
    @ObservedObject private var place: EditorPlace
    @State private var search = ""
    @State private var loaded: [EditorSheet.Entry]?
    @State private var order = EditorPlace.Order()

    init(kit: EditorKit, title: String, list: String?, options: [EditorSheet.Entry]?, now: EditorValue?, load: (() async -> [EditorSheet.Entry]?)? = nil, choose: @escaping (EditorSheet.Entry) -> Void) {
        self.kit = kit
        self.title = title
        self.list = list
        self.options = options
        self.now = now
        self.load = load
        self.choose = choose
        place = kit.place
    }
    private var all: [EditorSheet.Entry]? { (options ?? list.flatMap { kit.session.lists[$0] } ?? loaded)?.filter { $0.choose != false } }
    private func shown(_ all: [EditorSheet.Entry]) -> [EditorSheet.Entry] {
        let tags = kit.place.hidden(kit.session.info), words = search.trimmingCharacters(in: .whitespaces)
        let found = all.filter { entry in !kit.isHidden(entry, list, tags) && (words.isEmpty || WordSearch.finds(words, in: [entry.name, entry.group ?? "", entry.detail ?? ""])) }
        guard let stat = kit.session.info?.stats.first(where: { $0.id == order.by }) else { return found }
        let up = (stat.low == true) != order.turned
        return found.filter { $0.stats?[stat.id]?.double != nil }.sorted { a, b in
            let x = a.stats?[stat.id]?.double ?? 0, y = b.stats?[stat.id]?.double ?? 0
            return x == y ? a.name < b.name : up ? x < y : x > y
        }
    }
    private func row(_ entry: EditorSheet.Entry) -> some View {
        Button { choose(entry) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: entry.name).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    if let detail = entry.detail { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let value = entry.stats?[order.by] { Text(verbatim: value.words).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }
                if entry.value == now { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(kit.look.accent) }
            }.frame(minHeight: 50).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(entry.value == now ? .isSelected : [])
    }
    var body: some View {
        let entries = all, shown = entries.map(shown) ?? [], filters = entries.map { kit.filters($0, list) } ?? []
        let stats = (kit.session.info?.stats ?? []).filter { stat in (entries ?? []).contains { $0.stats?[stat.id] != nil } }
        VStack(spacing: 0) {
            Text(verbatim: title).font(.headline).padding(.top, 18).padding(.bottom, 10)
            if (entries?.count ?? 0) > 12 {
                HStack(spacing: 8) {
                    EditorSearch(hint: "Search", text: $search, look: kit.look)
                    if !stats.isEmpty {
                        Menu {
                            Button { order = .init() } label: { if order.by.isEmpty { Label("Usual Order", systemImage: "checkmark") } else { Text("Usual Order") } }
                            ForEach(stats) { stat in
                                Button { order = order.by == stat.id ? .init(by: stat.id, turned: !order.turned) : .init(by: stat.id) } label: {
                                    if order.by == stat.id { Label { Text(verbatim: stat.name) } icon: { Image(systemName: order.turned ? "arrow.up" : "arrow.down") } } else { Text(verbatim: stat.name) }
                                }
                            }
                        } label: { EditorTool(name: "Sort By", look: kit.look) }
                    }
                    EditorFilterMenu(filters: filters, info: kit.session.info, place: place, look: kit.look)
                }.padding(.horizontal, 16).padding(.bottom, 10)
            }
            if entries == nil { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if shown.isEmpty { Text("Nothing found").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                ScrollViewReader { scroll in
                    List {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                            VStack(alignment: .leading, spacing: 0) {
                                if order.by.isEmpty, let group = entry.group, index == 0 || shown[index - 1].group != group { Text(verbatim: group).font(.footnote).foregroundStyle(.secondary).padding(.top, 14).padding(.bottom, 4) }
                                row(entry)
                            }.plainRow(20).id(entry.id)
                        }
                    }.modifier(PlainRows()).id(order.by + (order.turned ? "-" : "+")).onAppear { if let now, shown.count > 12, order.by.isEmpty { scroll.scrollTo(now, anchor: .center) } }
                }
            }
        }
        .frame(minWidth: 320, idealWidth: 460, minHeight: 200, idealHeight: min(600, CGFloat((entries?.count ?? 6) * 54 + 80)))
        .presentationBackground(kit.look.raised).presentationDetents([.medium, .large])
        .task { if options == nil, list == nil, let load { loaded = await load() ?? [] } }
    }
}
