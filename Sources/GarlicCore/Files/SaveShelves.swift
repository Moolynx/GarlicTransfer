import Foundation

/// The folders of this app in the Files app.
///
/// What is in them belongs to the person, who may move, rename or delete it at any
/// time. So the app notes where it put something, and never puts it there a second
/// time. Decrypted saves are edited right in these folders. Of everything else, the
/// app keeps its own copy.
public actor SaveShelves {
    public enum Shelf: String, CaseIterable, Sendable {
        case downloads = "Downloads"
        case decrypted = "Decrypted"
        case encrypted = "Encrypted"
        /// Kept by SaveBackups.
        case backups = "Backups"
    }

    private struct Place: Codable {
        /// Below the documents of this app. Empty once the app took it away.
        var path: [String]
        var date: Date
    }

    private let documents: URL
    private let notes: URL
    private let staging: URL
    private var places: [UUID: Place] = [:]
    private let files = FileManager.default

    /// - Parameter home: a private folder, for the notes and for things that are not complete yet.
    public init(documents: URL, home: URL) {
        self.documents = documents.standardizedFileURL
        notes = home.appendingPathComponent("files.json")
        staging = home.appendingPathComponent("Shelving", isDirectory: true)
        if let data = try? Data(contentsOf: notes), let known = try? JSONDecoder().decode([UUID: Place].self, from: data) { places = known }
    }

    /// Makes the folders, so the Files app shows them before there is anything in them.
    public func prepare() throws {
        try? files.removeItem(at: staging)
        for shelf in Shelf.allCases { try Disk.makeFolder(documents.appendingPathComponent(shelf.rawValue, isDirectory: true)) }
    }

    private func write() throws { try JSONEncoder().encode(places).write(to: notes, options: .atomic) }

    // MARK: Finding

    /// Whether this was put there once, no matter what happened to it since.
    public func knows(_ id: UUID) -> Bool { places[id] != nil }

    private func url(_ place: Place) -> URL? { place.path.isEmpty ? nil : place.path.reduce(documents) { $0.appendingPathComponent($1) } }

    /// Where something is now. Nil when the person moved or deleted it. A link could lead anywhere, so it does not count.
    private func found(_ id: UUID) -> URL? {
        guard let place = places[id], let url = url(place), files.fileExists(atPath: url.path) else { return nil }
        var step = documents
        for name in place.path {
            step.appendPathComponent(name)
            if (try? step.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != false { return nil }
        }
        return url
    }

    /// The folder of a decrypted save.
    public func folder(of id: UUID) throws -> URL {
        guard let url = found(id), (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            throw GarlicError.told("The folder of this save is not in the Files app any more. Put it back, or decrypt the save again.")
        }
        return url
    }

    /// It was there, and now it is not.
    public func isGone(_ id: UUID) -> Bool {
        guard let place = places[id], let url = url(place) else { return false }
        return !files.fileExists(atPath: url.path)
    }

    /// When the folder of a decrypted save was filled. Anything newer in it is a change.
    public func date(of id: UUID) -> Date? { places[id]?.date }

    // MARK: Putting there

    /// "Name", then "Name 2" and so on, because two saves can have the same name.
    private func free(_ name: String, in folder: URL) -> URL {
        var number = 1
        while true {
            let url = folder.appendingPathComponent(number == 1 ? name : "\(name) \(number)")
            if !files.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    private func put(_ id: UUID, _ thing: URL, on shelf: Shelf, in folders: [String], as name: String) throws {
        let folder = ([shelf.rawValue] + folders.map { SafeName.make($0) }).reduce(documents) { $0.appendingPathComponent($1, isDirectory: true) }
        try Disk.makeFolder(folder)
        let target = free(SafeName.make(name, atMost: 200), in: folder)
        try files.moveItem(at: thing, to: target)
        places[id] = Place(path: Array(target.standardizedFileURL.pathComponents.dropFirst(documents.pathComponents.count)), date: Date())
        do { try write() } catch {
            places[id] = nil
            try? files.removeItem(at: target)
            throw error
        }
    }

    private func stage() throws -> URL {
        try Disk.makeFolder(staging)
        return staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    /// Copies a file there. The storage only holds it once, until one of the two changes.
    public func copy(_ id: UUID, _ file: URL, to shelf: Shelf, in folders: [String], as name: String) throws {
        guard !knows(id) else { return }
        let copy = try stage()
        defer { try? files.removeItem(at: copy) }
        try files.copyItem(at: file, to: copy)
        try? files.setAttributes(Disk.unlockedOnce, ofItemAtPath: copy.path)
        try put(id, copy, on: shelf, in: folders, as: name)
    }

    /// Puts a decrypted save there, to be looked at and edited.
    /// - Parameter folder: the save when it is unpacked already. It moves.
    public func open(_ id: UUID, _ archive: URL, folder: URL? = nil, in folders: [String], as name: String) throws {
        guard !knows(id) else { return }
        if let folder, (try? put(id, folder, on: .decrypted, in: folders, as: name)) != nil { return }
        let fresh = try stage()
        defer { try? files.removeItem(at: fresh) }
        try put(id, SaveFolder.unpack(archive, to: fresh).url, on: .decrypted, in: folders, as: name)
    }

    /// Undoes everything that was changed in a decrypted save, or brings back a backup of
    /// it. The folder is only exchanged when the other one is complete.
    /// - Parameter untouched: false for a backup, so that its edits are still seen as edits.
    public func restore(_ id: UUID, from archive: URL, untouched: Bool = true) throws {
        let folder = try folder(of: id), fresh = try stage(), old = try stage()
        defer {
            try? files.removeItem(at: fresh)
            try? files.removeItem(at: old)
        }
        let save = try SaveFolder.unpack(archive, to: fresh)
        try files.moveItem(at: folder, to: old)
        do { try files.moveItem(at: save.url, to: folder) } catch {
            try? files.moveItem(at: old, to: folder)
            throw error
        }
        places[id]?.date = untouched ? Date() : .distantPast
        try write()
    }

    // MARK: Taking away

    /// Takes something away, and the folders around it when nothing else is in them.
    public func remove(_ id: UUID) throws {
        guard let place = places[id] else { return }
        if var url = found(id) {
            try files.removeItem(at: url)
            for _ in place.path.dropFirst(2) {
                url.deleteLastPathComponent()
                let left = (try? files.contentsOfDirectory(atPath: url.path)) ?? ["?"]
                guard left.allSatisfy({ $0 == ".DS_Store" }) else { break }
                try? files.removeItem(at: url)
            }
        }
        // The note stays, or the next start would put it there again if something went wrong after this.
        places[id]?.path = []
        try write()
    }

    /// Forgets everything the app does not have any more.
    public func keepOnly(_ ids: Set<UUID>) {
        guard places.keys.contains(where: { !ids.contains($0) }) else { return }
        places = places.filter { ids.contains($0.key) }
        try? write()
    }
}
