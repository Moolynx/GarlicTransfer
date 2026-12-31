import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// One file of the folder "Editors": what can be changed in the saves of one game.
public struct EditorFile: Codable, Equatable, Hashable, Sendable {
    /// The ID its name begins with. The other regions of the game use the same file.
    public let game: String
    public let name: String
    /// What Git calls this content. A changed file has another one.
    public let sha: String

    /// More than this is not an editor.
    public static let largest = 25 * 1024 * 1024

    public init(game: String, name: String, sha: String) {
        self.game = game
        self.name = name
        self.sha = sha
    }
    /// Reads the list of a folder as GitHub sends it. Everything that is not an editor is left out.
    public static func list(_ data: Data) throws -> [EditorFile] {
        struct Entry: Decodable { let name, sha, type: String; let size: Int? }
        return try JSONDecoder().decode([Entry].self, from: data).compactMap { entry in
            let id = String(entry.name.prefix(9)).uppercased()
            guard entry.type == "file", entry.name.lowercased().hasSuffix(".js"), GameID.isPS5(id), entry.name.dropFirst(9).first == " ", (entry.size ?? 0) <= largest,
                  entry.sha.count == 40, entry.sha.allSatisfy(\.isHexDigit) else { return nil }
            return EditorFile(game: id, name: entry.name, sha: entry.sha)
        }
    }
    /// Whether this is what the list spoke of, complete and unchanged.
    public func isContent(_ data: Data) -> Bool {
        var hash = Insecure.SHA1()
        hash.update(data: Data("blob \(data.count)\0".utf8))
        hash.update(data: data)
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == sha.lowercased()
    }
    /// Whether the name of a file fits "slot*.sav". A star stands for any characters, a question mark for one.
    public static func fits(_ name: String, _ pattern: String) -> Bool {
        let words = NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "\\*", with: ".*").replacingOccurrences(of: "\\?", with: ".")
        return name.range(of: "^(?:" + words + ")$", options: [.regularExpression, .caseInsensitive]) != nil
    }
}
