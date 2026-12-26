import Foundation
import GarlicCore

/// Backups of edited saves, and saves that do not have to go to GarlicSaves twice.
extension Model {
    // MARK: Backups

    func lookForBackups() async {
        let found = await backupShelf.all()
        if found != backups { backups = found }
    }

    private func subject(of item: WorkItem) -> SaveBackup.Subject {
        SaveBackup.Subject(game: gameID(of: item.id) ?? item.game ?? "", slot: item.slot, owner: item.owner)
    }
    /// The backups of a decrypted save, also those from before it came from the PS5 again.
    func backups(of copy: UUID) -> [SaveBackup] {
        guard let item = line[copy] else { return [] }
        let wanted = subject(of: item)
        return backups.filter { $0.subject == wanted }
    }

    /// Keeps a packed save, when it was edited and the last backup is a different one.
    /// - Parameter archive: made already, or nil to pack the save now.
    @discardableResult
    func keepBackup(of copy: UUID, _ archive: URL? = nil) async throws -> SaveBackup? {
        guard let item = line[copy], let untouched = result(of: item) else { return nil }
        let folder = try await shelves.folder(of: copy), date = await shelves.date(of: copy), staging = try staging()
        defer { try? FileManager.default.removeItem(at: staging) }
        let file = try await aside(.userInitiated) { () -> URL? in
            // Without edits the untouched copy is the backup.
            guard try !SaveChanges.compare(archive: untouched, folder: folder, extracted: date).isEmpty else { return nil }
            if let archive { return archive }
            let zip = staging.appendingPathComponent("save.zip")
            try SaveFolder.one(in: folder).pack(to: zip)
            return zip
        }
        guard let file else { return nil }
        let subject = subject(of: item), game = GameID.isPS5(subject.game) ? GameTitles.name(subject.game) : "Added Saves"
        let backup = try await backupShelf.keep(file, of: subject, title: game, name: item.slot)
        if backup != nil {
            log("Backup", "Kept a backup of \(item.slot).")
            await lookForBackups()
        }
        return backup
    }

    func backUpNow(_ copy: UUID) {
        guard !busy, !shelving else { return }
        launch(local: true) { [self] in
            status = "Making a backup…"
            let made = try await keepBackup(of: copy)
            status = made == nil ? "This backup is there already." : "Backup made."
        }
    }

    /// Brings a backup back into the folder of a save. What was there gets a backup of its own first.
    func restoreBackup(_ backup: SaveBackup, to copy: UUID) {
        guard !busy, !shelving, line[copy] != nil else { return }
        launch(local: true) { [self] in
            status = "Bringing the backup back…"
            let file = try await backupShelf.file(of: backup.id)
            try await keepBackup(of: copy)
            try await shelves.restore(copy, from: file, untouched: false)
            status = "The backup is back."
            refreshLibrary()
        }
    }

    func show(_ backup: SaveBackup) {
        Task {
            guard let folder = await backupShelf.place(of: backup.id)?.deletingLastPathComponent() else { return }
            if await openInFiles(folder) { return }
            fileNotice = FileNotice(title: "Open the Files app", message: "Backups are in On My \(Here.device), GarlicTransfer, Backups.")
        }
    }

    func deleteBackup(_ backup: SaveBackup) {
        Task {
            do { try await backupShelf.delete(backup.id) } catch { fileNotice = FileNotice(title: "The backup is still there", message: error.localizedDescription) }
            await lookForBackups()
        }
    }

    // MARK: The same save again

    /// An earlier decrypted copy of exactly this file. Its edits do not count: what comes
    /// back is the save as the PS5 had it.
    func decryptedBefore(_ file: PS5File) -> WorkItem? {
        let same = Set(downloads.filter { $0.id != file.id && $0.sum == file.sum && $0.size == file.size }.map(\.id))
        guard !same.isEmpty else { return nil }
        return items.last { item in
            item.operation == .decrypt && item.isDone && item.source.map(same.contains) == true && result(of: item).map { (try? ZipArchive($0)) != nil } == true
        }
    }

    /// A save the PS5 did not change since the last time shares its room with the older copy.
    func shareRoom(_ file: PS5File) async {
        guard let twin = downloads.first(where: { $0.id != file.id && $0.sum == file.sum && $0.size == file.size }) else { return }
        let new = url(of: file), old = url(of: twin)
        do {
            try await aside { try Disk.share(new, with: old, size: file.size, sha256: file.sum) }
            log("Files", "\(file.name) is the same as the copy from \(twin.arrived.formatted(date: .abbreviated, time: .shortened)). Both share their storage.")
        } catch { log("Files", "\(file.name) keeps its own storage. " + error.localizedDescription) }
    }
}
