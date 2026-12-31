import SwiftUI
import GarlicCore

/// The groups of an editor with the values an open file has now.
struct EditorSheet: Decodable {
    struct Limits: Decodable, Equatable {
        let min, max: EditorValue?
        let usual: [EditorValue]?
        /// The usual range is only what somebody tried, not what the game allows.
        let tried: Bool?
        func isUnusual(_ value: Double) -> Bool {
            guard let usual, usual.count == 2, let least = usual[0].double, let most = usual[1].double else { return false }
            return value < least || value > most
        }
        var words: String { tried == true ? "Never tried in the game" : "Outside the limits of the game" }
    }
    struct Entry: Decodable, Identifiable, Hashable {
        let value: EditorValue
        let name: String
        let group, detail, warning, tag: String?
        let choose: Bool?
        let stats: [String: EditorValue]?
        var id: EditorValue { value }
    }
    struct Control: Decodable, Identifiable {
        let id, kind, name: String
        let detail, status, warning, off, list, unit, look, pattern: String?
        let value: EditorValue?
        let limits: Limits?
        let options: [Entry]?
        /// The name of the value, when it is one of a list.
        let shown: String?
        let on: [EditorValue]?
        let count, bytes: Int?
        let step: Double?
        let columns: [Control]?
        let add, all: Bool?
        let delete: EditorValue?
        var isLong: Bool { kind == "table" || kind == "flags" }
    }
    struct Group: Decodable, Identifiable {
        let name: String
        let detail: String?
        let controls: [Control]
        let changes: Int
        var id: String { name }
    }
    let groups: [Group]
    /// By filter and list, which entries have the tag in this save.
    let tagged: [String: [String: EditorValue]]
    let changes: Int
}
struct EditorRow: Decodable, Identifiable {
    let id: EditorValue
    let level: Int
    let group, tag, ask: String?
    let stays: Bool?
    let cells: [String: EditorValue]
    let names: [String: String]
    /// The number of rows inside, by column and then by tag.
    let counts: [String: [String: Int]]
    /// Empty when the button works, or why it does not.
    let buttons: [String: String]
}

/// One file of a save, open in the editor of its game. Nothing is written before it is saved.
@MainActor final class EditorSession: ObservableObject {
    /// Larger files are for the hex editor.
    static let largest: Int64 = 64 * 1024 * 1024
    enum State: Equatable {
        case opening, open
        /// Why the editor cannot change this file.
        case closed(String)
    }
    /// A table, or the one inside a row.
    struct Table: Hashable { let path: [String]; let outer: EditorValue? }

    @Published private(set) var state = State.opening
    @Published private(set) var sheet: EditorSheet?
    @Published private(set) var rows: [Table: [EditorRow]] = [:]
    @Published private(set) var lists: [String: [EditorSheet.Entry]] = [:]
    @Published private(set) var changes = 0
    @Published private(set) var working = false
    /// This version of the game is new to the editor.
    @Published private(set) var warning = ""
    /// What a button did, by control.
    @Published private(set) var said: [String: String] = [:]
    @Published var notice: String?
    /// Values beyond what the game allows, by place.
    @Published private(set) var unusual: [String: String] = [:]
    /// What was there when the file was opened.
    private var first: [String: EditorValue] = [:]
    private var firstTags: [Table: [EditorValue: String]] = [:]
    private var firstOn: [String: Set<EditorValue>] = [:]
    private(set) var info: EditorInfo?
    /// Warnings somebody has read already.
    var accepted = Set<String>()
    private var url: URL?
    private var stamp: Date?
    private var engine: EditorEngine?
    /// Goes up with every file, so a slow answer for the last one is not shown.
    private var turn = 0

    private static func date(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
    private func forget() {
        sheet = nil; rows = [:]; lists = [:]; changes = 0; said = [:]; unusual = [:]; first = [:]; firstTags = [:]; firstOn = [:]; warning = ""; accepted = []
    }

    // MARK: Opening and saving

    private struct Opened: Decodable { let no, warning: String? }
    func open(_ url: URL, info: EditorInfo, engine: EditorEngine) async {
        turn += 1
        let mine = turn
        self.engine = engine
        self.info = info
        self.url = url
        forget()
        state = .opening
        do {
            let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            guard size <= Self.largest else { throw EditorTrouble(words: "This file is too large for the editor.") }
            stamp = Self.date(url)
            let answer: Opened = try await engine.ask("open", try await engine.offer(url), url.lastPathComponent)
            guard mine == turn else { return }
            if let no = answer.no { state = .closed(no); return }
            warning = answer.warning ?? ""
            try await look(mine)
            if mine == turn { state = .open }
        } catch { if mine == turn { state = .closed(error.localizedDescription) } }
    }
    func shut(_ words: String) { turn += 1; forget(); state = .closed(words) }

    /// Reads the page again, with the tables that are on it.
    private func look(_ mine: Int) async throws {
        guard let engine else { return }
        let sheet: EditorSheet = try await engine.ask("page")
        for name in Set(sheet.groups.flatMap(\.controls).flatMap { [$0.list] + ($0.columns ?? []).map(\.list) }.compactMap { $0 }) where lists[name] == nil {
            let list: [EditorSheet.Entry] = try await engine.ask("list", name)
            guard mine == turn else { return }
            lists[name] = list
        }
        guard mine == turn else { return }
        for control in sheet.groups.flatMap(\.controls) {
            if let value = control.value, first[control.id] == nil { first[control.id] = value }
            if let on = control.on, firstOn[control.id] == nil { firstOn[control.id] = Set(on) }
        }
        for table in rows.keys { try await read(table, mine) }
        guard mine == turn else { return }
        self.sheet = sheet
        changes = sheet.changes
    }
    private func read(_ table: Table, _ mine: Int) async throws {
        guard let engine else { return }
        let list: [EditorRow] = try await engine.ask("rows", table.path, table.outer?.plain ?? NSNull())
        guard mine == turn else { return }
        for row in list { for (column, value) in row.cells where first[place(table.path + [column], row.id)] == nil { first[place(table.path + [column], row.id)] = value } }
        if firstTags[table] == nil { firstTags[table] = Dictionary(list.map { ($0.id, $0.tag ?? "") }, uniquingKeysWith: { one, _ in one }) }
        rows[table] = list
    }
    /// The rows of a table, once it is on the page.
    func show(_ table: Table) {
        guard rows[table] == nil else { return }
        let mine = turn
        Task { do { try await read(table, mine) } catch { if mine == turn { notice = error.localizedDescription } } }
    }
    private func place(_ path: [String], _ row: EditorValue?) -> String { path.joined(separator: "/") + "|" + (row?.words ?? "") }
    /// Whether a value is another one than in the file.
    func isChanged(_ path: [String], _ row: EditorValue?, _ value: EditorValue?) -> Bool {
        guard let value else { return false }
        return (row == nil ? first[path[0]] : first[place(path, row)]).map { $0 != value } ?? false
    }
    /// Whether something in a long list was on when the file was opened. It stays in sight when it is turned off.
    func wasOn(_ control: String, _ value: EditorValue) -> Bool { firstOn[control]?.contains(value) == true }
    /// Rows that got their tag through a change stay until the file is opened again.
    func isHidden(_ row: EditorRow, in table: Table, _ tags: Set<String>) -> Bool {
        guard let tag = row.tag, tags.contains(tag) else { return false }
        return firstTags[table]?[row.id] == tag
    }
    /// Entries of a list that a filter hides in this save.
    func tagged(_ tag: String, _ list: String) -> Set<EditorValue> {
        if case .list(let values)? = sheet?.tagged[tag]?[list] { return Set(values) }
        return []
    }

    // MARK: Changing

    private struct Changed: Decodable { let said: String?; let error: String?; let row: EditorValue?; let changes: Int }
    /// The row that was added last.
    private(set) var added: EditorValue?
    /// One step. The engine refuses what does not fit in the save.
    @discardableResult func change(_ what: String, _ path: [String], row: EditorValue? = nil, value: EditorValue? = nil, on: Bool? = nil, values: [EditorValue]? = nil, outer: EditorValue? = nil) async -> Bool {
        // One step after the other, however fast somebody taps.
        while working { try? await Task.sleep(nanoseconds: 20_000_000) }
        guard let engine, state == .open else { return false }
        let mine = turn
        working = true
        defer { working = false }
        var step: [String: Any] = ["do": what, "path": path, "value": value?.plain ?? NSNull()]
        if let row { step["row"] = row.plain }
        if let on { step["on"] = on }
        if let values { step["values"] = values.map(\.plain) }
        if let outer { step["outer"] = outer.plain }
        do {
            let answer: Changed = try await engine.ask("change", step)
            guard mine == turn else { return false }
            added = answer.row
            if let error = answer.error { notice = error } else { said = answer.said.flatMap { $0.isEmpty ? nil : [place(path, row): $0] } ?? [:] }
            try await look(mine)
            return answer.error == nil
        } catch {
            guard mine == turn else { return false }
            broken(error)
            return false
        }
    }
    func words(after path: [String], _ row: EditorValue? = nil) -> String? { said[place(path, row)] }
    /// The engine is gone, and the steps with it. The file is untouched.
    private func broken(_ error: Error) {
        turn += 1
        forget()
        state = .closed(error.localizedDescription + " Nothing was saved. Open the file again.")
    }
    struct Cell: Decodable { let limits: EditorSheet.Limits?; let options: [EditorSheet.Entry]? }
    /// What one cell can be.
    func cell(_ path: [String], _ row: EditorValue) async -> Cell? {
        guard let engine else { return nil }
        return try? await engine.ask("cell", path, row.plain)
    }
    /// Remembers a value the game itself does not allow, to ask once before saving.
    func note(_ path: [String], _ row: EditorValue?, _ limits: EditorSheet.Limits?, _ value: Double) { unusual[place(path, row)] = limits?.isUnusual(value) == true ? limits?.words : nil }
    func note(at path: [String], _ row: EditorValue?) -> String? { unusual[place(path, row)] }

    func undoAll() async {
        guard let engine, !working else { return }
        let mine = turn
        working = true
        defer { working = false }
        do {
            _ = try await engine.call("undoAll", [])
            said = [:]; unusual = [:]
            try await look(mine)
        } catch { if mine == turn { broken(error) } }
    }
    private struct Finished: Decodable { let error: String?; let size: Int?; let changes: Int? }
    /// Writes the file. The engine has opened the result again and compared every value before that.
    func save(_ model: Model) async -> Bool {
        guard let engine, let url, state == .open, !working else { return false }
        guard changes > 0 else { return true }
        let mine = turn
        working = true
        defer { working = false }
        do {
            guard Self.date(url) == stamp else { throw EditorTrouble(words: "This file was changed somewhere else. Close the editor and open it again.") }
            let done: Finished = try await engine.ask("finish")
            if let error = done.error { notice = error; try await look(mine); return false }
            guard let size = done.size, size > 0 else { throw EditorTrouble(words: "The editor returned no file.") }
            var bytes = Data(capacity: size)
            // Three bytes are four letters, so the parts can be put together.
            while bytes.count < size {
                let answer = try await engine.call("part", [bytes.count, 3 * 1024 * 1024])
                guard let part = Data(base64Encoded: answer), !part.isEmpty else { throw EditorTrouble(words: "The editor returned no file.") }
                bytes.append(part)
            }
            guard bytes.count == size else { throw EditorTrouble(words: "The editor returned an incomplete file.") }
            guard Self.date(url) == stamp else { throw EditorTrouble(words: "This file was changed somewhere else. Close the editor and open it again.") }
            let ready = bytes
            try await aside(.userInitiated) { try ready.write(to: url, options: .atomic) }
            stamp = Self.date(url)
            model.refreshLibrary()
            _ = try await engine.call("kept", [])
            first = [:]; said = [:]; unusual = [:]; firstTags = [:]; firstOn = [:]
            try await look(mine)
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }
}
