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
    private static let number: CGFloat = 92, choice: CGFloat = 168, toggle: CGFloat = 58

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
    private func width(_ column: EditorSheet.Control) -> CGFloat { column.kind == "number" ? Self.number : column.kind == "choice" ? Self.choice : Self.toggle }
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
    @ViewBuilder private func tools(_ all: [EditorRow]) -> some View {
        let long = all.count >= 12, filters = filters(all)
        if long || !filters.isEmpty || control.add == true {
            HStack(spacing: 8) {
                if long { EditorSearch(hint: "Search", text: place.searching(key), look: look); sorting } else { Spacer(minLength: 0) }
                EditorFilterMenu(filters: filters, info: session.info, place: place, look: look)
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
            tools(all).plainRow(22)
            if !all.isEmpty, !beside.isEmpty { titles.plainRow(22) }
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                VStack(alignment: .leading, spacing: 0) {
                    if plain, let group = row.group, index == 0 || shown[index - 1].group != group { Text(verbatim: group).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.top, 16).padding(.bottom, 6) }
                    line(row, all, tree: tree, tags)
                }.plainRow(22)
            }
            if shown.isEmpty { Text(all.isEmpty ? "Nothing here" : "Nothing found").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 64).plainRow(22) }
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 80).plainRow(22).onAppear { session.show(table) }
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
        let risky = on ? entries.filter { $0.warning != nil } : []
        kit.careful(control.warning, control.id, control.name) {
            kit.careful(risky.isEmpty ? nil : risky.count == 1 ? risky[0].name + ": " + (risky[0].warning ?? "") : "\(risky.count) of them can cause trouble. Tap one to read why.", control.id + "|all", "Turn All On") {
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
                    EditorWords(name: entry.name, detail: entry.detail ?? "", look: kit.look)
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

    private func titled(_ control: EditorSheet.Control) -> some View {
        let note = session.note(at: [control.id], nil)
        let side = EditorValueControl(kit: kit, path: [control.id], control: control, value: control.value)
        let words = EditorWords(name: control.name, detail: control.off.map { $0.isEmpty ? control.detail ?? "" : $0 } ?? control.detail ?? "", note: note, beta: isBeta(control), look: look)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { words.frame(minWidth: 200, maxWidth: .infinity, alignment: .leading); side }
            VStack(alignment: .leading, spacing: 10) { words; side }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 10).frame(minHeight: 60)
    }
    private func action(_ control: EditorSheet.Control) -> some View {
        let said = session.words(after: [control.id])
        return HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                EditorWords(name: control.name, detail: control.off ?? control.detail ?? "", beta: isBeta(control), look: look)
                if let said { Text(verbatim: said).font(.footnote).foregroundStyle(look.accent) }
            }
            Spacer(minLength: 0)
            PillButton(title: "Apply", look: look, height: ButtonHeight.row) { kit.careful(control.warning, control.id, control.name) { Task { await session.change("run", [control.id]) } } }
                .accessibilityLabel(Text("Apply")+Text(verbatim: " " + control.name))
        }.padding(.vertical, 10).frame(minHeight: 60)
    }
    private func link(_ title: String, _ detail: String, _ count: String, beta: Bool = false, _ stop: EditorPlace.Stop) -> some View {
        Button { place.path.append(stop) } label: {
            HStack(spacing: 14) {
                EditorWords(name: title, detail: detail, beta: beta, look: look).foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                Text(verbatim: count).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.padding(.vertical, 10).frame(minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(.plain)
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
    private func heading(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if let detail, !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
        }.padding(.top, 18).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var controls: some View {
        let longs = group.controls.filter(\.isLong), single = longs.count == 1 ? longs[0].id : nil
        heading(group.name, group.detail).plainRow(22)
        ForEach(group.controls) { control in
            Group {
                if control.isLong {
                    if control.id != single { link(control.name, control.off ?? control.detail ?? "", count(control), beta: isBeta(control), .long(.init(path: [control.id], outer: nil), control.name)).disabled(control.off != nil) }
                    else if group.controls.count > 1 || control.name != group.name { heading(control.name, control.detail) } else if let detail = control.detail { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary).padding(.bottom, 6) }
                }
                else if control.kind == "action" { action(control).disabled(control.off != nil).opacity(control.off == nil ? 1 : 0.6) }
                else if control.off != nil { titled(control).disabled(true).opacity(0.6) }
                else { titled(control) }
            }.overlay(alignment: .top) { if !(control.id == single) { EditorDivider(look: look) } }.plainRow(22)
            if control.id == single { long(control, .init(path: [control.id], outer: nil)) }
        }
    }

    // MARK: One row with everything in it

    @ViewBuilder private func row(_ table: EditorSession.Table, _ id: EditorValue) -> some View {
        if let control = control(table.path), let row = session.rows[table]?.first(where: { $0.id == id }) {
            let columns = control.columns ?? [], tags = place.hidden(session.info)
            ForEach(columns) { column in
                let path = table.path + [column.id]
                Group {
                    if column.kind == "table" {
                        if let counts = row.counts[column.id] { link(column.name, column.detail ?? "", counts.filter { !tags.contains($0.key) }.values.reduce(0, +).formatted(), .long(.init(path: path, outer: id), column.name)) }
                    } else if column.kind == "action" {
                        if let why = row.buttons[column.id] {
                            HStack(spacing: 20) {
                                EditorWords(name: column.name, detail: why.isEmpty ? column.detail ?? "" : why, look: look)
                                Spacer(minLength: 0)
                                PillButton(title: "Apply", look: look, height: ButtonHeight.row) { kit.careful(column.warning, path.joined(separator: "/"), column.name) { Task { await session.change("run", path, row: id) } } }.disabled(!why.isEmpty)
                            }.padding(.vertical, 10).frame(minHeight: 60)
                        }
                    } else if let value = row.cells[column.id] {
                        HStack(spacing: 20) {
                            EditorWords(name: column.name, detail: column.detail ?? "", note: session.note(at: path, id), look: look)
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
                heading(stop.title, nil).padding(.top, -14).plainRow(22)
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
    }
}
