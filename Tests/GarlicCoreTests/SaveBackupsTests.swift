import Foundation
import XCTest
@testable import GarlicCore

final class SaveBackupsTests: FolderCase {
    private let one = SaveBackup.Subject(game: "PPSA21705", slot: "sdimg_playline0", owner: "0123456789ABCDEF")
    private var home: URL { place("home") }
    private var documents: URL { place("documents") }
    private func shelf() throws -> SaveBackups {
        try Disk.makeFolder(home)
        return SaveBackups(documents: documents, home: home)
    }
    private func archive(_ seed: Int) throws -> URL { try zip(MadeUp.save(data: MadeUp.bytes(3000, seed: seed))) }
    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: documents.path + "/Backups/Kingdom Come Deliverance II - PPSA21705").sorted() }
    private func moment(_ minute: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 6, minute: minute))! }

    func testKeepsWhatChangedAndNamesItByDate() async throws {
        let backups = try shelf(), first = try archive(1)
        let made = try await backups.keep(first, of: one, title: "Kingdom Come Deliverance II", name: "sdimg_playline0", at: moment(32))
        XCTAssertEqual(try names(), ["2026-12-26 06.32 playline0.zip"])
        let same = try await backups.keep(first, of: one, title: "Kingdom Come Deliverance II", name: "sdimg_playline0", at: moment(40))
        XCTAssertNil(same, "nothing changed")
        _ = try await backups.keep(archive(2), of: one, title: "Kingdom Come Deliverance II", name: "sdimg_playline0", at: moment(32))
        XCTAssertEqual(try names(), ["2026-12-26 06.32 playline0 2.zip", "2026-12-26 06.32 playline0.zip"])
        // It is a normal archive of a save.
        let file = try await backups.file(of: XCTUnwrap(made).id)
        XCTAssertEqual(try SaveFolder.unpack(file, to: place("out")).sfo().game, "PPSA00001")
        // A new start still knows them.
        let again = try shelf(), all = await again.all()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all.map(\.subject), [one, one])
    }

    func testKeepsTheLastTenOfEachSave() async throws {
        let backups = try shelf(), other = SaveBackup.Subject(game: one.game, slot: "sdimg_playline1", owner: one.owner)
        _ = try await backups.keep(archive(99), of: other, title: "Kingdom Come Deliverance II", name: "sdimg_playline0", at: moment(0))
        for number in 1...13 { _ = try await backups.keep(archive(number), of: one, title: "Kingdom Come Deliverance II", name: "sdimg_playline0", at: moment(number)) }
        let all = await backups.all()
        XCTAssertEqual(all.filter { $0.subject == one }.map { Calendar.current.component(.minute, from: $0.date) }, Array((4...13).reversed()))
        XCTAssertEqual(all.filter { $0.subject == other }.count, 1, "another save has its own ten")
        XCTAssertEqual(try names().count, 11)
    }

    func testWhatSomebodyMovedOrChangedIsLeftAlone() async throws {
        let backups = try shelf(), folder = documents.appendingPathComponent("Backups/Kingdom Come Deliverance II - PPSA21705")
        let first = try await backups.keep(archive(1), of: one, title: "Kingdom Come Deliverance II", name: "sdimg_playline0", at: moment(1)), second = try await backups.keep(archive(2), of: one, title: "Kingdom Come Deliverance II", name: "sdimg_playline0", at: moment(2))
        try FileManager.default.moveItem(at: folder.appendingPathComponent("2026-12-26 06.01 playline0.zip"), to: folder.appendingPathComponent("Before the big battle.zip"))
        let left = await backups.all()
        XCTAssertEqual(left, [second])
        do { _ = try await backups.file(of: XCTUnwrap(first).id); XCTFail("it is gone") } catch {}
        for number in 3...14 { _ = try await backups.keep(archive(number), of: one, title: "Kingdom Come Deliverance II", name: "sdimg_playline0", at: moment(number)) }
        XCTAssertTrue(try names().contains("Before the big battle.zip"))
        let newest = await backups.all()[0]
        try Data("other".utf8).write(to: folder.appendingPathComponent("2026-12-26 06.14 playline0.zip"))
        do { _ = try await backups.file(of: newest.id); XCTFail("changed") } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
        try await backups.delete(newest.id)
        XCTAssertFalse(try names().contains("2026-12-26 06.14 playline0.zip"))
    }

    /// A backup holds edits, and they have to show as edits when it is back.
    func testARestoredBackupStillCountsAsEdited() async throws {
        try Disk.makeFolder(home)
        let shelves = SaveShelves(documents: documents, home: home), id = UUID(), untouched = try archive(1)
        try await shelves.prepare()
        XCTAssertTrue(FileManager.default.fileExists(atPath: documents.path + "/Backups"))
        try await shelves.open(id, untouched, in: ["Game"], as: "slot")
        try await shelves.restore(id, from: archive(2), untouched: false)
        let folder = try await shelves.folder(of: id), date = await shelves.date(of: id)
        XCTAssertEqual(try SaveChanges.compare(archive: untouched, folder: folder, extracted: date).map(\.path), ["data/slot.bin"])
        try await shelves.restore(id, from: untouched)
        let now = await shelves.date(of: id)
        XCTAssertEqual(try SaveChanges.compare(archive: untouched, folder: shelvesFolder(folder), extracted: now), [])
    }
    private func shelvesFolder(_ url: URL) -> URL { URL(fileURLWithPath: url.path) }

    func testTwinsShareTheirRoom() throws {
        let old = place("old"), new = place("new"), bytes = MadeUp.bytes(9000)
        try bytes.write(to: old)
        try bytes.write(to: new)
        let facts = try LinkFile.read(new)
        try Disk.share(new, with: old, size: facts.size, sha256: facts.sha256)
        XCTAssertEqual(try Data(contentsOf: new), bytes)
        // Each is a file of its own.
        try Data("x".utf8).write(to: old)
        XCTAssertEqual(try Data(contentsOf: new), bytes)
        // A damaged twin never replaces a good file.
        XCTAssertThrowsError(try Disk.share(new, with: old, size: facts.size, sha256: facts.sha256))
        XCTAssertEqual(try Data(contentsOf: new), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["new", "old"])
    }
}
