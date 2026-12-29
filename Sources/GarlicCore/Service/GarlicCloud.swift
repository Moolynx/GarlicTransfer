import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A copy of a whole game on GarlicSaves.
public struct CloudBackup: Codable, Identifiable, Equatable, Sendable {
    /// What is in it, as its name says.
    public enum Content: String, Codable, Sendable { case original, edited, shared }
    public let id: String
    public let game: String
    public let name: String
    public let bytes: Int64
    public let date: Date

    static let ending = ".gsbackup"
    /// Such as "PPSA21705-edited-4-saves.gsbackup". The other apps only write the game.
    public static func name(_ game: String, _ content: Content, _ saves: Int) -> String { "\(game)-\(content.rawValue)-\(saves)-saves\(ending)" }
    private var parts: [Substring] { name.dropLast(Self.ending.count).split(separator: "-") }
    /// Nil when another app made it.
    public var content: Content? { parts.count == 4 ? Content(rawValue: String(parts[1])) : nil }
    public var saves: Int? { content == nil ? nil : Int(parts[2]) }

    public init(id: String, game: String, name: String, bytes: Int64, date: Date) { (self.id, self.game, self.name, self.bytes, self.date) = (id, game, name, bytes, date) }
}

/// Where the parts of a new backup go.
public struct CloudPlan: Sendable {
    public let id: String
    public let places: [URL]
}

extension GarlicSaves {
    private static func isID(_ text: String) -> Bool { text.count == 32 && text.allSatisfy { $0.isHexDigit && $0.isASCII } }

    private struct List: Decodable {
        /// One that makes no sense must not hide the others.
        struct Entry: Decodable {
            let id: String?, title_id: String?, name: String?, state: String?, created_at: String?, size_bytes: Double?
        }
        struct Loose: Decodable {
            let entry: Entry?
            init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
        }
        let write: Bool?
        let backups: [Loose]?
    }

    /// "2026-12-26T12:34:56.789Z", with or without the end. It is always in UTC.
    static func cloudDate(_ text: String?) -> Date? {
        guard let text, text.count >= 19 else { return nil }
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.timeZone = TimeZone(identifier: "UTC")
        reader.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return reader.date(from: text.prefix(19).replacingOccurrences(of: " ", with: "T"))
    }

    /// The backups of PS5 games, newest first. Nil when this account may not have any.
    public func cloudBackups() async throws -> [CloudBackup]? {
        let answer = try await ask(request("api/v1/cloud/list"), patience: 30)
        if answer.status == 404 { return nil }
        let list = try read(List.self, from: answer)
        guard list.write == true else { return nil }
        return (list.backups ?? []).compactMap(\.entry).compactMap { entry -> CloudBackup? in
            guard entry.state == "ready", let id = entry.id, Self.isID(id), let game = entry.title_id, GameID.isPS5(game), let name = entry.name, name.hasSuffix(CloudBackup.ending),
                  let size = entry.size_bytes, size >= 1, size <= Double(CloudFile.largest) else { return nil }
            return CloudBackup(id: id, game: game, name: name, bytes: Int64(size), date: Self.cloudDate(entry.created_at) ?? .distantPast)
        }.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    /// The storage is somewhere else, and gets nothing but the file. The sign-in never goes there.
    private func storage(_ text: String, _ id: String) throws -> URL {
        guard let url = URL(string: text), url.scheme == "https" || url.host == address.host, url.host?.isEmpty == false, url.user == nil, url.password == nil, url.path.contains(id) else {
            throw GarlicError.told("GarlicSaves sent an address this app does not trust.")
        }
        return url
    }

    /// Asks for room for a new backup.
    public func startCloud(_ name: String, game: String, size: Int64) async throws -> CloudPlan {
        struct Plan: Decodable { let id: String; let part_size: Int; let urls: [String] }
        let plan = try read(Plan.self, from: try await ask(request("api/v1/cloud/start", json: ["name": name, "title_id": game, "size": size]), patience: 60))
        guard Self.isID(plan.id) else { throw GarlicError.told("GarlicSaves sent an answer this app does not understand.") }
        do {
            guard plan.part_size == CloudFile.part, plan.urls.count == CloudFile.parts(size) else { throw GarlicError.told("GarlicSaves wants the backup in another way than this app knows.") }
            return CloudPlan(id: plan.id, places: try plan.urls.map { try storage($0, plan.id) })
        } catch {
            try? await deleteCloud(plan.id)
            throw error
        }
    }
    /// All parts are there.
    public func finishCloud(_ id: String) async throws { try accept(try await ask(request("api/v1/cloud/finish", json: ["id": id]), patience: 60)) }
    public func deleteCloud(_ id: String) async throws { try accept(try await ask(request("api/v1/cloud/delete", json: ["id": id]), patience: 45)) }
    /// Where a backup can be downloaded, for a while.
    public func cloudPlace(_ id: String) async throws -> URL {
        struct Place: Decodable { let url: String }
        return try storage(try read(Place.self, from: try await ask(request("api/v1/cloud/download", json: ["id": id]), patience: 45)).url, id)
    }

    /// Reads the start of a backup, to know whose it is before all of it is downloaded.
    /// - Returns: nil when the storage does not give a part of a file.
    public func cloudHead(_ place: URL) async throws -> CloudFile.Head? {
        var request = URLRequest(url: place, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("bytes=0-\(CloudFile.longestHead + 7)", forHTTPHeaderField: "Range")
        #if canImport(FoundationNetworking)
        let (bytes, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 206 else { return nil }
        return try CloudFile.head(bytes)?.head
        #else
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 206 else { return nil }
        var start = Data(), wanted = 8
        for try await byte in bytes {
            start.append(byte)
            guard start.count == wanted else { continue }
            if let found = try CloudFile.head(start) { return found.head }
            guard wanted == 8 else { return nil }
            wanted = 8 + start[4..<8].reduce(0) { $0 << 8 | Int($1) }
        }
        return nil
        #endif
    }
}
