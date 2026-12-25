import Foundation

/// A decrypted save the way it was before something happened to it.
public struct SaveBackup: Codable, Identifiable, Equatable, Sendable {
    /// Which save it is, also when the same one came from the PS5 again later.
    public struct Subject: Codable, Hashable, Sendable {
        public let game: String
        public let slot: String
        /// The PSN account it belongs to. Empty when nobody knows.
        public let owner: String

        public init(game: String, slot: String, owner: String?) {
            self.game = game
            self.slot = slot.lowercased()
            self.owner = owner?.lowercased() ?? ""
        }
    }

    public let id: UUID
    public let subject: Subject
    public let date: Date
    public let bytes: Int64
    let sum: String
    /// Below the documents of this app.
    let path: [String]
}

/// The Backups folder in the Files app. Every backup is a normal ZIP with one save in it.
///
/// The files belong to the person, who may move or delete them. The app only ever
/// deletes a backup it made itself, and only when there are ten newer ones of the same save.
public actor SaveBackups {
    public static let most = 10

    private let documents: URL
    private let notes: URL
    private var known: [SaveBackup] = []
    private let files = FileManager.default

    /// - Parameter home: a private folder, for the notes.
    public init(documents: URL, home: URL) {
        self.documents = documents.standardizedFileURL
        notes = home.appendingPathComponent("backups.json")
        if let data = try? Data(contentsOf: notes), let list = try? JSONDecoder().decode([SaveBackup].self, from: data) { known = list }
    }

    private func url(_ backup: SaveBackup) -> URL { backup.path.reduce(documents) { $0.appendingPathComponent($1) } }
    private func write() throws { try JSONEncoder().encode(known).write(to: notes, options: .atomic) }

    /// All backups that are still where the app put them, newest first.
    public func all() -> [SaveBackup] {
        known.filter { files.fileExists(atPath: url($0).path) }.sorted { $0.date > $1.date }
    }

    /// The file of a backup, after a look whether it is still the same.
    public func file(of id: UUID) throws -> URL {
        guard let backup = known.first(where: { $0.id == id }), files.fileExists(atPath: url(backup).path) else {
            throw GarlicError.told("This backup is not in the Files app any more.")
        }
        guard try LinkFile.read(url(backup)).sha256 == backup.sum else { throw GarlicError.told("This backup was changed or damaged. To use it anyway, add its ZIP with “Add from Files”.") }
        return url(backup)
    }

    /// Where a backup is, to show it in the Files app.
    public func place(of id: UUID) -> URL? { known.first { $0.id == id }.map(url) }

    /// Keeps a copy of an archive. The storage only holds it once as long as the archive is there, too.
    /// - Parameters:
    ///   - title: the name of the game.
    ///   - name: the save as the PS5 calls it, for the name of the file.
    /// - Returns: nil when the last backup of this save is the same.
    @discardableResult
    public func keep(_ archive: URL, of subject: SaveBackup.Subject, title: String, name: String, at date: Date = Date()) throws -> SaveBackup? {
        let found = try LinkFile.read(archive), mine = all().filter { $0.subject == subject }
        guard mine.first?.sum != found.sha256 else { return nil }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd HH.mm"
        let slot = name.lowercased().hasPrefix("sdimg_") ? String(name.dropFirst(6)) : name
        let shelf = [SaveShelves.Shelf.backups.rawValue, SafeName.make("\(title) - \(subject.game)", atMost: 120)], file = SafeName.make(day.string(from: date) + " " + slot, atMost: 120)
        let folder = shelf.reduce(documents) { $0.appendingPathComponent($1, isDirectory: true) }
        try Disk.makeFolder(folder)
        var target = file + ".zip", number = 1
        while files.fileExists(atPath: folder.appendingPathComponent(target).path) {
            number += 1
            target = "\(file) \(number).zip"
        }
        let place = folder.appendingPathComponent(target), backup = SaveBackup(id: UUID(), subject: subject, date: date, bytes: Int64(clamping: found.size), sum: found.sha256, path: shelf + [target])
        try files.copyItem(at: archive, to: place)
        try? files.setAttributes(Disk.unlockedOnce, ofItemAtPath: place.path)
        let old = mine.dropFirst(Self.most - 1), before = known
        known = known.filter { one in files.fileExists(atPath: url(one).path) && !old.contains(where: { $0.id == one.id }) } + [backup]
        do { try write() } catch {
            known = before
            try? files.removeItem(at: place)
            throw error
        }
        for one in old { try? files.removeItem(at: url(one)) }
        return backup
    }

    public func delete(_ id: UUID) throws {
        guard let backup = known.first(where: { $0.id == id }) else { return }
        let place = url(backup), folder = place.deletingLastPathComponent()
        if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
        if (try? files.contentsOfDirectory(atPath: folder.path))?.allSatisfy({ $0 == ".DS_Store" }) == true { try? files.removeItem(at: folder) }
        known.removeAll { $0.id == id }
        try write()
    }
}
