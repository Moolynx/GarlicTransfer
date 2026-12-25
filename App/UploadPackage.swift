import Foundation
import GarlicCore

/// One save that goes to the PS5.
struct UploadSave: Sendable {
    /// The encrypted file.
    let file: URL
    /// The copy from the PS5 it takes the place of, or is. A new save has none.
    let original: PS5File?
    /// It goes back exactly as it came.
    var untouched = false
}

/// All saves of one game for one user, checked and complete, the way the PS5 wants
/// them. Nothing in here talks to a PS5.
struct UploadPackage: Sendable {
    /// Holds copies of everything, so nobody can change it while it is on its way.
    let folder: URL
    let upload: LinkUpload
    let game: String
    let user: String

    var sizes: [UInt64] { upload.files.map(\.size) }
    var bytes: UInt64 { sizes.reduce(0, +) }

    /// Copies the PS5 makes by itself, in case a save breaks. It counts them separately, too.
    private static func isSpare(_ name: String) -> Bool { name.hasPrefix("sdimg_sce_bu_") || (name.hasPrefix("sce_bu_") && name.hasSuffix(".bin")) }

    /// - Parameters:
    ///   - account: whose saves these are. Only when nothing was changed, the folder on the PS5 says it, too.
    ///   - memory: what the PS5 said about itself.
    ///   - end: how the PS5 closed the list of files when it sent these saves.
    static func make(_ saves: [UploadSave], game: String, account: String?, memory: PS5Memory, end: Data? = nil, in root: URL, now: Date = Date()) throws -> UploadPackage {
        guard !saves.isEmpty, saves.count <= 512, GameID.isPS5(game) else { throw GarlicError.told("Choose the saves of one PS5 game.") }
        let originals = saves.compactMap(\.original)
        guard originals.allSatisfy({ $0.game == game && $0.user == originals[0].user }) else { throw GarlicError.told("These saves belong to more than one game or user.") }
        guard account != nil || saves.allSatisfy(\.untouched) else { throw GarlicError.told("Choose the account these saves are for.") }

        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try Disk.makeFolder(folder)
        do {
            let user = try user(account, home: originals.first?.user, PS5List(memory.list).users)
            let ready = try saves.enumerated().map { index, save in try copy(save, to: folder.appendingPathComponent("\(index)")) }
            guard Set(ready.map { $0.name.lowercased() }).count == ready.count else { throw GarlicError.told("Two of these saves have the same place on the PS5.") }
            let size = ready.reduce(0) { $0 + $1.size }
            guard PS5Record.fits(Int64(clamping: size)) else { throw GarlicError.told("These saves are more than 4 GB together. A PS5 does not take that much at once.") }

            let file = folder.appendingPathComponent("list")
            try memory.list.write(to: file)
            let (entry, login) = try PS5List.only(game, of: user, size: size, spare: ready.reduce(0) { $0 + (isSpare($1.name) ? $1.size : 0) }, in: file, now: now)
            let place = PS5Record.folder(user: user.id, game: game)
            let files = try ready.map { save in
                let path = place + "/" + save.name, record: Data
                if let original = save.original { record = try PS5Record.changed(original.record, entry: entry, path: path, size: save.size) } else { record = try PS5Record.new(entry: entry, path: path, size: save.size, saved: now) }
                return LinkFile(path: path, name: save.name, size: save.size, sha256: save.sha256, record: record, url: save.file, blocks: save.blocks)
            }
            guard let number = UInt32(user.id, radix: 16) else { throw SmallDatabase.unreadable }
            let upload = LinkUpload(catalogue: try Data(contentsOf: file), entry: entry, userID: number, login: login, country: memory.countries[user.id], files: files, end: end.flatMap { PS5Record.isEnd($0, of: entry) ? $0 : nil } ?? PS5Record.end(of: entry))
            return UploadPackage(folder: folder, upload: upload, game: game, user: user.name)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Whose saves these are. A save that takes the place of another one has to stay with its user.
    private static func user(_ account: String?, home: String?, _ users: [PS5User]) throws -> PS5User {
        if let home {
            guard let user = users.first(where: { $0.id == home }) else { throw GarlicError.told("The user these saves came from is not on this PS5.") }
            guard account == nil || user.account == account?.lowercased() else { throw GarlicError.told("These saves are for another account than the user they came from.") }
            return user
        }
        return try PS5User.owner(of: account ?? "", in: users)
    }

    private struct Ready {
        let name: String
        let file: URL
        let size: UInt64
        let sha256: String
        let blocks: [UInt32]
        let original: PS5File?
    }

    /// Copies a save and reads it once. The small checksums are compared again while it is sent.
    private static func copy(_ save: UploadSave, to file: URL) throws -> Ready {
        try Task.checkCancellation()
        try FileManager.default.copyItem(at: save.file, to: file)
        try? FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: file.path)
        let read = try LinkFile.read(file), own = save.file.lastPathComponent
        if let original = save.original {
            if save.untouched {
                guard read.size == original.size, read.sha256 == original.sum else { throw GarlicError.told("The untouched copy of “\(original.name)” on this iPad is damaged. Get it from your PS5 again.") }
            } else {
                // With or without "sdimg_" in front, it is the same save.
                guard SharedSaves.key(own) == SharedSaves.key(original.name), PS5Image.isImage(file) else { throw GarlicError.told("“\(own)” does not belong in the place of “\(original.name)”.") }
            }
            return Ready(name: original.name, file: file, size: read.size, sha256: read.sha256, blocks: read.blocks, original: original)
        }
        guard PS5Image.isImage(file), PS5Image.isSlot(own) else { throw GarlicError.told("“\(own)” is not an encrypted PS5 save.") }
        return Ready(name: own, file: file, size: read.size, sha256: read.sha256, blocks: read.blocks, original: nil)
    }
}
