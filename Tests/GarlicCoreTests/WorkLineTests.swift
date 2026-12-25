import Foundation
import XCTest
@testable import GarlicCore

final class WorkLineTests: XCTestCase {
    private func item(_ operation: GarlicCore.Operation = .decrypt, source: UUID? = nil, game: String? = nil) -> WorkItem { WorkItem(operation, slot: "sdimg_a", input: "sdimg_a", source: source, game: game) }
    private let job = Job(job_id: "j", job_token: nil)

    func testNewSavesJoinWhatIsWaiting() {
        var line = WorkLine()
        let a = item(), b = item(), c = item(.encrypt), d = item()
        line.add([a])
        line.add([b, c])
        XCTAssertEqual(line.batch(.decrypt).map(\.id), [a.id, b.id])
        for id in [a.id, b.id] { line.finish(id, output: "r", owner: nil) }
        XCTAssertEqual(line.batch(.decrypt).count, 2, "the last batch stays on screen")
        line.add([d])
        XCTAssertEqual(line.batch(.decrypt).map(\.id), [d.id], "a new one begins")
        XCTAssertEqual(line.pending(.encrypt).map(\.id), [c.id])
        XCTAssertEqual(line.batch(.resign), [])
    }

    func testPaidJobsComeFirstAndOnlyOneIsSentAtATime() {
        var line = WorkLine()
        let items = (0..<4).map { _ in item() }
        line.add(items)
        func next(_ busy: Set<UUID> = [], sending: Bool = false, skip: Set<UUID> = [], most: Int = 2, maySend: Bool = true) -> WorkLine.Step? {
            line.next(.decrypt, busy: busy, sending: sending, skip: skip, most: most, maySend: maySend)
        }
        XCTAssertEqual(next(), .send(items[0].id))
        XCTAssertNil(next(sending: true))
        XCTAssertNil(next(maySend: false))
        XCTAssertEqual(next(skip: [items[0].id]), .send(items[1].id))
        line.send(items[2].id)
        line.accept(items[2].id, job)
        XCTAssertEqual(next(maySend: false), .follow(items[2].id, job))
        XCTAssertEqual(next([items[2].id]), .send(items[0].id))
        XCTAssertNil(next([items[2].id], most: 1), "without Priority there is one at a time")
        line.send(items[3].id)
        line.accept(items[3].id, job)
        XCTAssertNil(next([items[2].id, items[3].id]))
        XCTAssertNil(line.next(.decrypt, busy: [items[2].id], sending: false, skip: [], most: 1, maySend: true))
    }

    func testSharedJobsMoveTogether() {
        var line = WorkLine()
        let items = (0..<3).map { _ in item(.encrypt) }, image = SaveFolder.Image(name: "sdimg_a", size: 9000)
        line.add(items)
        line.send(items[0].id, with: [items[1].id], images: [items[0].id: image])
        XCTAssertEqual(line.items.map(\.state), [.sending, .sending, .waiting])
        XCTAssertEqual(line[items[0].id]?.image, image)
        XCTAssertEqual(line.companions(of: items[1].id), [items[0].id, items[1].id])
        line.accept(items[0].id, job)
        XCTAssertEqual(line.next(.encrypt, busy: [], sending: false, skip: [], most: 1, maySend: true), .follow(items[0].id, job), "one job, not two")
        line.putBack(items[1].id, alone: true)
        XCTAssertEqual(line.items.map(\.state), [.waiting, .waiting, .waiting])
        XCTAssertEqual(line.items.map(\.alone), [true, true, false])
        XCTAssertNil(line[items[0].id]?.leader)
        XCTAssertNil(line[items[0].id]?.job)
    }

    func testNothingIsSentAgainByItself() {
        var line = WorkLine()
        let a = item(), b = item()
        line.add([a, b])
        line.send(a.id, with: [b.id])
        // The app was closed at this moment. After the start it cannot know.
        XCTAssertNil(line.next(.decrypt, busy: [], sending: false, skip: [], most: 2, maySend: true))
        XCTAssertFalse(line.canSendAgain(line.items[0], active: true))
        XCTAssertTrue(line.canSendAgain(line.items[0], active: false))
        line.sendAgain(a.id)
        XCTAssertEqual(line.items.map(\.state), [.waiting, .waiting])
        XCTAssertEqual(line.items.map(\.alone), [true, true])
        line.send(a.id)
        line.accept(a.id, job)
        line.lose(a.id)
        XCTAssertTrue(line.canSendAgain(line.items[0], active: true))
        line.fail(b.id)
        XCTAssertEqual(line.next(.decrypt, busy: [], sending: false, skip: [], most: 2, maySend: true), nil)
        line.sendAgain(b.id)
        XCTAssertFalse(line.items[1].state != .waiting)
    }

    func testResultsAndWhatTheyCameFrom() {
        let original = UUID()
        var line = WorkLine()
        let opened = item(source: original), closed = item(.encrypt, source: opened.id, game: "PPSA00002"), signed = item(.resign, source: closed.id), stranger = item()
        line.add([opened, closed, signed, stranger])
        XCTAssertEqual(line.made(from: [original]), [opened.id, closed.id, signed.id])
        XCTAssertEqual(line.origin(of: signed.id), original)
        XCTAssertEqual(line.origin(of: original), original)
        let game: (UUID) -> String? = { $0 == original ? "PPSA00001" : nil }
        XCTAssertEqual(line.game(of: opened.id, original: game), "PPSA00001")
        XCTAssertEqual(line.game(of: signed.id, original: game), "PPSA00002")
        XCTAssertNil(line.game(of: stranger.id, original: game))
        XCTAssertFalse(line.canRemove(line[opened.id]!), "others are made from it")
        XCTAssertTrue(line.canRemove(line[signed.id]!))
        line.finish(signed.id, output: "result", owner: "x")
        XCTAssertFalse(line.canRemove(line[signed.id]!), "a result is deleted, not taken out of line")
        XCTAssertEqual(line.remove([stranger.id]).map(\.id), [stranger.id])
        XCTAssertEqual(line.items.count, 3)
        // A damaged file must not send the app in circles.
        var a = item(), b = item(source: a.id)
        a.source = b.id
        b.source = a.id
        let circle = WorkLine([a, b])
        _ = circle.origin(of: a.id)
        XCTAssertNil(circle.game(of: a.id, original: { _ in nil }))
    }

    func testIsWrittenDownAndReadAgain() throws {
        var line = WorkLine()
        let a = item(), b = item()
        line.add([a, b])
        line.send(a.id, with: [b.id])
        line.accept(a.id, Job(job_id: "j", job_token: "t"))
        XCTAssertEqual(try JSONDecoder().decode(WorkLine.self, from: JSONEncoder().encode(line)), line)
    }
}
