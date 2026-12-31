import SwiftUI
import GarlicCore

/// The rows of a table as lines of a list: search, sorting, filters, and what can be changed without opening a row.
struct EditorTableRows: View {
    let kit: EditorKit
    @ObservedObject var session: EditorSession
    @ObservedObject var place: EditorPlace
    let table: EditorSession.Table
    let control: EditorSheet.Control
    @State private var adding = false
    @State private var added: EditorSheet.Entry?
    private static let choice: CGFloat = 168, toggle: CGFloat = 58

    init(kit: EditorKit, table: EditorSession.Table, control: EditorSheet.Control) {
        self.kit = kit
        session = kit.session
        place = kit.place
        self.table = table
        self.control = control
    }
    private var look: PadLook { kit.look }
    private var key: String { table.path.joined(separator: "/") + "|" + (table.outer?.words ?? "") }
    private var columns: [EditorSheet.Control] { control.columns ?? [] }
    private var first: EditorSheet.Control? { columns.first }

    // MARK: Words

    private func words(_ column: EditorSheet.Control, _ row: EditorRow) -> String? {
        if let name = row.names[column.id] { return name }
        guard let value = row.cells[column.id] else { return nil }
        if column.kind == "choice" { return "Unknown, " + value.words }
        if column.kind == "switch" { return value.isOn ? "On" : "Off" }
        return column.unit == nil || column.kind == "time" ? value.words : value.words + " " + (column.unit ?? "")
    }
    private func name(_ row: EditorRow) -> String { first.flatMap { words($0, row) } ?? "Unknown" }
    /// Columns that stand beside the name and can be changed there.
    private var beside: [EditorSheet.Control] { Array(columns.dropFirst().filter { ["number", "choice", "switch"].contains($0.kind) }.prefix(kit.wide ? 2 : 1)) }
    private func width(_ column: EditorSheet.Control) -> CGFloat { column.kind == "number" ? kit.number : column.kind == "choice" ? Self.choice : Self.toggle }
    private func below(_ row: EditorRow, _ tags: Set<String>) -> String {
        let ids = Set(beside.map(\.id))
        return columns.dropFirst().filter { !ids.contains($0.id) }.compactMap { column -> String? in
            if column.kind == "table" {
                let count = row.counts[column.id].map { $0.filter { !tags.contains($0.key) }.values.reduce(0, +) }
                return count.map { "\(column.name) \($0)" }
            }
            guard column.kind != "action", let text = words(column, row), !text.isEmpty else { return nil }
            return column.kind == "info" && row.cells[column.id]?.double == nil ? text : column.name + " " + text
        }.prefix(kit.wide ? 5 : 3).joined(separator: ", ")
    }
    /// There is more in the row than what stands beside its name.
    private func opens(_ row: EditorRow) -> Bool {
        let ids = Set(beside.map(\.id))
        return columns.enumerated().contains { index, column in
            if column.kind == "table" { return row.counts[column.id] != nil }
            if column.kind == "action" { return row.buttons[column.id] != nil }
            return !ids.contains(column.id) && (index == 0 ? column.kind != "info" && !(column.kind == "choice" && control.add == true) : column.kind != "info") && row.cells[column.id] != nil
        }
    }

    // MARK: Which rows

    private func visible(_ all: [EditorRow], _ tags: Set<String>) -> [EditorRow] {
        let search = (place.search[key] ?? "").trimmingCharacters(in: .whitespaces), order = place.order[key] ?? .init()
        var rows = all.filter { !session.isHidden($0, in: table, tags) }
        if !search.isEmpty {
            // A row of a tree stays when something inside it was found.
            var keep = Set<EditorValue>(), above: [EditorRow] = []
            for row in rows {
                above = above.filter { $0.level < row.level } + [row]
                if WordSearch.finds(search, in: columns.compactMap { words($0, row) } + [row.group ?? ""]) { keep.formUnion(above.map(\.id)) }
            }
            rows = rows.filter { keep.contains($0.id) }
        } else if order.by.isEmpty, all.contains(where: { $0.level > 0 }) {
            // Closed parts of a tree. A long one starts closed.
            let open = place.open[key] ?? (rows.count > 60 ? [] : Set(rows.map(\.id)))
            var closed: Int?
            rows = rows.filter { row in
                if let level = closed, row.level > level { return false }
                closed = open.contains(row.id) ? nil : row.level
                return true
            }
        }
        guard !order.by.isEmpty else { return rows }
        let sorted: [EditorRow]
        if let stat = session.info?.stats.first(where: { "stat|" + $0.id == order.by }), let list = first?.list {
            let entries = Dictionary((session.lists[list] ?? []).map { ($0.value, $0.stats?[stat.id]?.double) }, uniquingKeysWith: { one, _ in one })
            let up = stat.low == true
            sorted = rows.sorted { a, b in
                let x = first.flatMap { a.cells[$0.id] }.flatMap { entries[$0] ?? nil }, y = first.flatMap { b.cells[$0.id] }.flatMap { entries[$0] ?? nil }
                guard let x else { return false }
                guard let y else { return true }
                return up ? x < y : x > y
            }
        } else if let column = columns.first(where: { $0.id == order.by }) {
            sorted = rows.sorted { a, b in
                if column.kind == "number" || column.kind == "time" || a.names[column.id] == nil && a.cells[column.id]?.double != nil { return (a.cells[column.id]?.double ?? -.infinity) > (b.cells[column.id]?.double ?? -.infinity) }
                return (words(column, a) ?? "").localizedStandardCompare(words(column, b) ?? "") == .orderedAscending
            }
        } else { return rows }
        return order.turned ? sorted.reversed() : sorted
    }
    private func tree(_ all: [EditorRow]) -> Set<EditorValue> {
        Set(zip(all, all.dropFirst()).filter { $1.level > $0.level }.map(\.0.id))
    }
    private func turn(_ row: EditorRow, _ all: [EditorRow]) {
        var open = place.open[key] ?? (all.count > 60 ? [] : Set(all.map(\.id)))
        if open.contains(row.id) { open.remove(row.id) } else { open.insert(row.id) }
        withAnimation(.snappy(duration: 0.25)) { place.open[key] = open }
    }

    // MARK: Adding and deleting

    /// The new row stands at the end, so it opens to be filled in.
    private func add(_ value: EditorValue?) {
        kit.careful(control.warning, key, control.name) {
            Task {
                guard await session.change("add", table.path, value: value, outer: table.outer) else { return }
                place.search[key] = nil
                if let id = session.added, let row = session.rows[table]?.first(where: { $0.id == id }), opens(row) { place.path.append(.row(table, id, name(row))) }
            }
        }
    }
    private func remove(_ row: EditorRow) {
        let go: @MainActor () -> Void = { Task { await session.change("remove", table.path, row: row.id, outer: table.outer) } }
        if let warning = row.ask { kit.ask(AppQuestion(title: "Delete \(name(row))?", message: warning, answers: [.init(title: "Delete", final: true) { go() }])) } else { go() }
    }
    private func canDelete(_ row: EditorRow) -> Bool { control.delete?.isOn == true && row.stays != true }

    // MARK: Lines

    private var sorting: some View {
        let order = place.order[key] ?? .init(), entries = first?.list.flatMap { session.lists[$0] } ?? []
        let stats = (session.info?.stats ?? []).filter { stat in entries.contains { $0.stats?[stat.id] != nil } }
        func line(_ id: String, _ name: String) -> some View {
            Button { place.order[key] = order.by == id ? .init(by: id, turned: !order.turned) : .init(by: id) } label: {
                if order.by == id { Label { Text(verbatim: name) } icon: { Image(systemName: order.turned ? "arrow.up" : "arrow.down") } } else { Text(verbatim: name) }
            }
        }
        return Menu {
            Button { place.order[key] = nil } label: { if order.by.isEmpty { Label("Order in the Save", systemImage: "checkmark") } else { Text("Order in the Save") } }
            Section { ForEach(columns.filter { !["table", "action"].contains($0.kind) }) { line($0.id, $0.name) } }
            if !stats.isEmpty { Section { ForEach(stats) { line("stat|" + $0.id, $0.name) } } }
        } label: { EditorTool(name: "Sort By", look: look) }
    }
    private func filters(_ all: [EditorRow]) -> [EditorInfo.Filter] {
        let tags = Set(all.compactMap(\.tag) + all.flatMap { $0.counts.values.flatMap(\.keys) })
        return (session.info?.filters ?? []).filter { tags.contains($0.tag) }
    }
    /// Raises one column in the rows that are shown.
    private func raise(_ column: EditorSheet.Control, _ rows: [EditorRow]) {
        kit.careful([(control.name, control.warning), (column.name, column.warning)], key + "|" + column.id, "Max All") {
            Task { await session.change("max", table.path + [column.id], outer: table.outer, rows: rows.filter { $0.cells[column.id] != nil }.map(\.id)) }
        }
    }
    @ViewBuilder private func tools(_ all: [EditorRow], _ shown: [EditorRow]) -> some View {
        let long = all.count >= 12, filters = filters(all), raised = columns.filter { $0.kind == "number" && $0.all == true }
        if long || !filters.isEmpty || control.add == true || !raised.isEmpty {
            HStack(spacing: 8) {
                if long { EditorSearch(hint: "Search", text: place.searching(key), look: look); sorting } else { Spacer(minLength: 0) }
                EditorFilterMenu(filters: filters, info: session.info, place: place, look: look)
                if raised.count == 1 { PillButton(title: "Max All", look: look, height: ButtonHeight.row) { raise(raised[0], shown) }.disabled(shown.isEmpty).accessibilityHint(Text(verbatim: raised[0].name)) }
                else if !raised.isEmpty { Menu { ForEach(raised) { column in Button { raise(column, shown) } label: { Text(verbatim: column.name) } } } label: { EditorTool(name: "Max All", look: look) }.disabled(shown.isEmpty) }
                if control.add == true { PillButton(title: "Add", look: look, height: ButtonHeight.row) { if first?.kind == "choice", first?.list != nil { adding = true } else { add(nil) } }
                    .popover(isPresented: $adding) {
                        EditorPicker(kit: kit, title: "Add " + (first?.name ?? control.name), list: first?.list, options: nil, now: nil) { entry in added = entry; adding = false }
                            .onDisappear {
                                guard let entry = added else { return }
                                added = nil
                                kit.careful(entry.warning, key + "|" + entry.value.words, entry.name) { add(entry.value) }
                            }
                    }
                }
            }.padding(.vertical, 8)
        }
    }
    private var titles: some View {
        HStack(spacing: 12) {
            Text(verbatim: first?.name ?? "")
            Spacer(minLength: 0)
            ForEach(beside) { Text(verbatim: $0.name).lineLimit(1).minimumScaleFactor(0.7).frame(width: width($0)) }
            Color.clear.frame(width: 32, height: 1)
        }.font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
    }
    private func line(_ row: EditorRow, _ all: [EditorRow], tree: Set<EditorValue>?, _ tags: Set<String>) -> some View {
        let below = below(row, tags), more = opens(row), folds = tree?.contains(row.id) == true
        let open = place.open[key]?.contains(row.id) ?? (all.count <= 60)
        func enter() { if folds { turn(row, all) } else if more { place.path.append(.row(table, row.id, name(row))) } }
        return HStack(spacing: 12) {
            if tree != nil {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14).opacity(folds ? 1 : 0).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name(row)).font(.callout.weight(.medium)).foregroundStyle(first.map { session.isChanged(table.path + [$0.id], row.id, row.cells[$0.id]) } == true ? look.accent : Color.primary).lineLimit(2)
                if !below.isEmpty { Text(verbatim: below).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
            ForEach(beside) { column in
                Group {
                    if let value = row.cells[column.id] { EditorValueControl(kit: kit, path: table.path + [column.id], row: row.id, control: column, value: value, shown: row.names[column.id], small: true) } else { Color.clear.frame(height: 1) }
                }.frame(width: width(column))
            }
            ZStack {
                if more {
                    Button { place.path.append(.row(table, row.id, name(row))) } label: { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel(Text("More")+Text(verbatim: ", " + name(row)))
                } else if canDelete(row) {
                    Button { remove(row) } label: { Image(systemName: "trash").font(.system(size: 15)).foregroundStyle(Tone.red).frame(width: 32, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel(Text("Delete")+Text(verbatim: " " + name(row)))
                }
            }.frame(width: 32)
        }
        .padding(.leading, CGFloat(min(row.level, 5)) * 20).padding(.vertical, 7).frame(minHeight: 56).contentShape(Rectangle())
        .onTapGesture(perform: enter)
        .overlay(alignment: .top) { EditorDivider(look: look) }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { if canDelete(row) { Button { remove(row) } label: { Text("Delete") }.tint(Tone.redButton) } }
    }
    var body: some View {
        if let all = session.rows[table] {
            let tags = place.hidden(session.info), shown = visible(all, tags), plain = (place.order[key]?.by ?? "").isEmpty, tree = plain && all.contains { $0.level > 0 } ? tree(all) : nil
            tools(all, shown).plainRow(22)
            if !all.isEmpty, !beside.isEmpty { titles.plainRow(22) }
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                VStack(alignment: .leading, spacing: 0) {
                    if plain, let group = row.group, index == 0 || shown[index - 1].group != group { Text(verbatim: group).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.top, 16).padding(.bottom, 6) }
                    line(row, all, tree: tree, tags)
                }.plainRow(22)
            }
            if shown.isEmpty { Text(all.isEmpty ? "Nothing here" : "Nothing found").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 64).plainRow(22) }
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 80).plainRow(22)
        }
    }
}

/// Many switches, such as perks or recipes.
struct EditorFlagRows: View {
    let kit: EditorKit
    @ObservedObject var session: EditorSession
    @ObservedObject var place: EditorPlace
    let control: EditorSheet.Control

    init(kit: EditorKit, control: EditorSheet.Control) {
        self.kit = kit
        session = kit.session
        place = kit.place
        self.control = control
    }
    private var path: [String] { [control.id] }
    private func turn(_ entry: EditorSheet.Entry, _ on: Bool) {
        kit.careful(control.warning, control.id, control.name) {
            kit.careful(on ? entry.warning : nil, control.id + "|" + entry.value.words, entry.name) { Task { await session.change("flag", path, value: entry.value, on: on) } }
        }
    }
    private func turnAll(_ entries: [EditorSheet.Entry], _ on: Bool) {
        kit.careful(control.warning, control.id, control.name) {
            kit.careful(on ? entries.map { ($0.name, $0.warning) } : [], control.id + "|all", "Turn All On") {
                Task { await session.change("flags", path, on: on, values: entries.map(\.value)) }
            }
        }
    }
    var body: some View {
        let on = Set(control.on ?? []), entries = (control.list.flatMap { session.lists[$0] } ?? []).filter { $0.choose != false || on.contains($0.value) }
        let tags = place.hidden(session.info), words = (place.search[control.id] ?? "").trimmingCharacters(in: .whitespaces)
        let shown = entries.filter { entry in
            (on.contains(entry.value) || session.wasOn(control.id, entry.value) || !kit.isHidden(entry, control.list, tags)) && (words.isEmpty || WordSearch.finds(words, in: [entry.name, entry.group ?? "", entry.detail ?? ""]))
        }
        let filters = kit.filters(entries, control.list), long = entries.count >= 12
        if long || !filters.isEmpty || control.all != false {
            HStack(spacing: 8) {
                if long { EditorSearch(hint: "Search", text: place.searching(control.id), look: kit.look) } else { Spacer(minLength: 0) }
                EditorFilterMenu(filters: filters, info: session.info, place: place, look: kit.look)
                if control.all != false {
                    let off = shown.filter { !on.contains($0.value) }, lit = shown.filter { on.contains($0.value) }
                    PillButton(title: "All On", look: kit.look, height: ButtonHeight.row) { turnAll(off, true) }.disabled(off.isEmpty)
                    PillButton(title: "All Off", look: kit.look, height: ButtonHeight.row) { turnAll(lit, false) }.disabled(lit.isEmpty)
                }
            }.padding(.vertical, 8).plainRow(22)
        }
        ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
            VStack(alignment: .leading, spacing: 0) {
                if let group = entry.group, index == 0 || shown[index - 1].group != group { Text(verbatim: group).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.top, 16).padding(.bottom, 6) }
                HStack(spacing: 14) {
                    EditorWords(name: entry.name, detail: entry.detail ?? "", note: entry.note, look: kit.look)
                    Spacer(minLength: 0)
                    Toggle(isOn: Binding(get: { on.contains(entry.value) }, set: { turn(entry, $0) })) { Text(verbatim: entry.name) }.labelsHidden().tint(kit.look.button)
                }.padding(.vertical, 8).frame(minHeight: 54).overlay(alignment: .top) { EditorDivider(look: kit.look) }
            }.plainRow(22)
        }
        if shown.isEmpty { Text("Nothing found").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 64).plainRow(22) }
    }
}

/// A group of the editor, or something inside it that has a page of its own.
struct EditorGroupPage: View {
    let kit: EditorKit
    @ObservedObject var session: EditorSession
    @ObservedObject var place: EditorPlace
    let group: EditorSheet.Group

    init(kit: EditorKit, group: EditorSheet.Group) {
        self.kit = kit
        session = kit.session
        place = kit.place
        self.group = group
    }
    private var look: PadLook { kit.look }
    private func isBeta(_ control: EditorSheet.Control) -> Bool { control.status == "beta" && session.info?.status == "tested" }
    private func control(_ path: [String]) -> EditorSheet.Control? {
        path.dropFirst().reduce(session.sheet?.groups.flatMap(\.controls).first { $0.id == path.first }) { found, id in found?.columns?.first { $0.id == id } }
    }

    // MARK: Controls of the group

    private func help(_ control: EditorSheet.Control, _ path: [String]) -> (text: String, key: String, place: EditorPlace)? { control.help.map { ($0, path.joined(separator: "/"), place) } }
    private func words(_ control: EditorSheet.Control, _ path: [String], detail: String? = nil, row: EditorValue? = nil, value: EditorValue? = nil) -> EditorWords {
        EditorWords(name: control.name, detail: detail.flatMap { $0.isEmpty ? nil : $0 } ?? control.detail ?? "", note: control.note, alarm: session.alarm(path, row, control, value), beta: isBeta(control), help: help(control, path), look: look)
    }
    private func titled(_ control: EditorSheet.Control) -> some View {
        let side = EditorValueControl(kit: kit, path: [control.id], control: control, value: control.value)
        let words = words(control, [control.id], detail: control.off, value: control.value)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { words.frame(minWidth: 200, maxWidth: .infinity, alignment: .leading); side }
            VStack(alignment: .leading, spacing: 10) { words; side }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 10).frame(minHeight: 60)
    }
    private func action(_ control: EditorSheet.Control) -> some View {
        let said = session.words(after: [control.id])
        return HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                words(control, [control.id], detail: control.off)
                if let said { Text(verbatim: said).font(.footnote).foregroundStyle(look.accent) }
            }
            Spacer(minLength: 0)
            PillButton(title: "Apply", look: look, height: ButtonHeight.row) { kit.careful(control.warning, control.id, control.name) { Task { await session.change("run", [control.id]) } } }
                .accessibilityLabel(Text("Apply")+Text(verbatim: " " + control.name))
        }.padding(.vertical, 10).frame(minHeight: 60)
    }
    /// Opens a list that has a page of its own.
    private func link(_ control: EditorSheet.Control, _ path: [String], outer: EditorValue? = nil, _ count: String) -> some View {
        HStack(spacing: 14) {
            words(control, path, detail: control.off)
            Spacer(minLength: 0)
            Text(verbatim: count).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(.vertical, 10).frame(minHeight: 60).contentShape(Rectangle())
        .onTapGesture { if control.off == nil { place.path.append(.long(.init(path: path, outer: outer), control.name)) } }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isButton)
    }
    private func count(_ control: EditorSheet.Control) -> String {
        if control.kind == "flags" { return "\(control.on?.count ?? 0) on" }
        return control.count.map { $0.formatted() } ?? ""
    }
    @ViewBuilder private func long(_ control: EditorSheet.Control, _ table: EditorSession.Table) -> some View {
        if let off = control.off { Text(verbatim: off).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 14).plainRow(22) }
        else if control.kind == "flags" { EditorFlagRows(kit: kit, control: control) }
        else { EditorTableRows(kit: kit, table: table, control: control).id(table) }
    }
    private func heading(_ title: String, _ detail: String? = nil, help: String? = nil, note: EditorNote? = nil, _ key: String = "", beta: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if beta { Text("Beta").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(look.soft)) }
                if help != nil { EditorHelpButton(place: place, key: key, name: title) }
            }
            if let detail, !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
            if let note { EditorNoteLine(note: note) }
            EditorHelpText(place: place, key: key, help: help, look: look)
        }.padding(.top, 18).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Sections

    /// The numbers of a section that Max All can raise.
    private func raised(_ name: String) -> [EditorSheet.Control] { group.controls.filter { $0.section == name && $0.kind == "number" && $0.off == nil } }
    private func isFull(_ control: EditorSheet.Control) -> Bool {
        guard let most = control.limits?.usual?.last?.double, let now = control.value?.double else { return true }
        return now >= most
    }
    private func section(_ name: String) -> some View {
        let more = group.sections?[name], key = "section|" + group.name + "|" + name, numbers = raised(name)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                if more?.help != nil { EditorHelpButton(place: place, key: key, name: name) }
                Spacer(minLength: 12)
                if more?.all == true {
                    PillButton(title: "Max All", look: look, height: ButtonHeight.row) {
                        kit.careful(numbers.map { ($0.name, $0.warning) }, key, "Max All") { Task { await session.change("max", [numbers[0].id], ids: numbers.map(\.id)) } }
                    }.disabled(numbers.allSatisfy(isFull)).accessibilityLabel(Text("Max All") + Text(verbatim: ", " + name))
                }
            }
            if let note = more?.note { EditorNoteLine(note: note) }
            EditorHelpText(place: place, key: key, help: more?.help, look: look)
        }.padding(.top, 24).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading)
    }
    /// Lists that stand on the page of the group. The others have a page of their own.
    private var here: Set<String> {
        let longs = group.controls.filter(\.isLong)
        return Set(longs.filter { longs.count == 1 || session.isShort($0) }.map(\.id))
    }
    @ViewBuilder private var controls: some View {
        let here = here
        heading(group.name, group.detail, help: group.help, note: group.note, "group|" + group.name).plainRow(22)
        ForEach(Array(group.controls.enumerated()), id: \.element.id) { index, control in
            let last = index > 0 ? group.controls[index - 1] : nil, starts = control.section != last?.section
            VStack(alignment: .leading, spacing: 0) {
                if starts, let name = control.section { section(name) } else if starts { Color.clear.frame(height: 24) }
                Group {
                    if here.contains(control.id) {
                        if group.controls.count > 1 || control.name != group.name { heading(control.name, control.detail, help: control.help, note: control.note, control.id, beta: isBeta(control)) }
                        else if control.detail != nil || control.note != nil { VStack(alignment: .leading, spacing: 4) { if let detail = control.detail { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }; if let note = control.note { EditorNoteLine(note: note) } }.padding(.bottom, 6) }
                    }
                    else if control.isLong { link(control, [control.id], count(control)).opacity(control.off == nil ? 1 : 0.6) }
                    else if control.kind == "action" { action(control).disabled(control.off != nil).opacity(control.off == nil ? 1 : 0.6) }
                    else if control.off != nil { titled(control).disabled(true).opacity(0.6) }
                    else { titled(control) }
                }.frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .top) { if !here.contains(control.id) { EditorDivider(look: look) } }
            }.plainRow(22)
            if here.contains(control.id) { long(control, .init(path: [control.id], outer: nil)) }
        }
    }
    /// What has to be read for this page.
    private var tables: Set<EditorSession.Table> {
        guard !place.path.isEmpty else { let here = here; return Set(group.controls.filter { $0.kind == "table" && $0.off == nil && here.contains($0.id) }.map { .init(path: [$0.id], outer: nil) }) }
        return Set(place.path.compactMap { stop in
            switch stop {
            case .long(let table, _): return control(table.path)?.kind == "table" ? table : nil
            case .row(let table, _, _): return table
            }
        })
    }

    // MARK: One row with everything in it

    @ViewBuilder private func row(_ table: EditorSession.Table, _ id: EditorValue) -> some View {
        if let control = control(table.path), let row = session.rows[table]?.first(where: { $0.id == id }) {
            let columns = control.columns ?? [], tags = place.hidden(session.info)
            ForEach(columns) { column in
                let path = table.path + [column.id]
                Group {
                    if column.kind == "table" {
                        if let counts = row.counts[column.id] { link(column, path, outer: id, counts.filter { !tags.contains($0.key) }.values.reduce(0, +).formatted()) }
                    } else if column.kind == "action" {
                        if let why = row.buttons[column.id] {
                            HStack(spacing: 20) {
                                words(column, path, detail: why)
                                Spacer(minLength: 0)
                                PillButton(title: "Apply", look: look, height: ButtonHeight.row) { kit.careful(column.warning, path.joined(separator: "/"), column.name) { Task { await session.change("run", path, row: id) } } }.disabled(!why.isEmpty)
                            }.padding(.vertical, 10).frame(minHeight: 60)
                        }
                    } else if let value = row.cells[column.id] {
                        HStack(spacing: 20) {
                            words(column, path, row: id, value: value)
                            Spacer(minLength: 0)
                            EditorValueControl(kit: kit, path: path, row: id, control: column, value: value, shown: row.names[column.id])
                        }.padding(.vertical, 10).frame(minHeight: 60)
                    }
                }.overlay(alignment: .top) { EditorDivider(look: look) }.plainRow(22)
            }
            if control.delete?.isOn == true, row.stays != true {
                RedButton(title: "Delete", wide: true) {
                    let go: @MainActor () -> Void = { if !place.path.isEmpty { place.path.removeLast() }; Task { await session.change("remove", table.path, row: id, outer: table.outer) } }
                    if let warning = row.ask { kit.ask(AppQuestion(title: "Delete?", message: warning, answers: [.init(title: "Delete", final: true) { go() }])) } else { go() }
                }.padding(.vertical, 18).plainRow(22)
            }
        } else { Text("This entry is not in the save any more.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 20).plainRow(22) }
    }
    private var back: some View {
        Button { if !place.path.isEmpty { place.path.removeLast() } } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .medium))
                Text(verbatim: place.path.count > 1 ? place.path[place.path.count - 2].title : group.name).font(.subheadline).lineLimit(1)
            }.foregroundStyle(.secondary).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.top, 8)
    }
    var body: some View {
        List {
            if let stop = place.path.last {
                back.plainRow(22)
                Group {
                    if case .long(let table, _) = stop, let control = control(table.path) { heading(stop.title, control.detail, help: control.help, note: control.note, table.path.joined(separator: "/")) } else { heading(stop.title) }
                }.padding(.top, -14).plainRow(22)
                switch stop {
                case .long(let table, _): if let control = control(table.path) { long(control, table) }
                case .row(let table, let id, _): row(table, id)
                }
            } else { controls }
        }
        .modifier(PlainRows()).scrollDismissesKeyboard(.interactively).contentMargins(.bottom, 24, for: .scrollContent)
        // Another page begins at its top.
        .id(group.name + place.path.map(\.title).joined(separator: "/"))
        .modifier(PanelCard(look: look))
        .onChange(of: tables, initial: true) { _, now in session.need(now) }
    }
}
