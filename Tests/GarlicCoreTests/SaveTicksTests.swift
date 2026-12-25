import XCTest
@testable import GarlicCore

final class SaveTicksTests:XCTestCase {
    private let a=UUID(),b=UUID(),c=UUID(),queued=UUID()
    private var available:Set<UUID> {[a,b,c]}
    private var game:Set<UUID> {[a,b,c,queued]}

    func testParentShowsOffPartialAndOn() {
        XCTAssertEqual(SaveTicks.state(game,ticked:[],available:available),.off)
        XCTAssertEqual(SaveTicks.state(game,ticked:[a],available:available),.partial)
        // A queued save cannot be ticked and must not hold the parent at partial.
        XCTAssertEqual(SaveTicks.state(game,ticked:[a,b,c],available:available),.on)
    }
    func testParentWithNothingToChooseIsUnavailable() {
        XCTAssertEqual(SaveTicks.state([queued],ticked:[],available:available),.unavailable)
        XCTAssertEqual(SaveTicks.state([],ticked:[a],available:available),.unavailable)
        XCTAssertEqual(SaveTicks.toggled([queued],ticked:[a],available:available),[a])
    }
    func testTogglingParentFillsThenClears() {
        let filled=SaveTicks.toggled(game,ticked:[b],available:available)
        XCTAssertEqual(filled,[a,b,c])
        XCTAssertFalse(filled.contains(queued))
        XCTAssertEqual(SaveTicks.toggled(game,ticked:filled,available:available),[])
    }
    func testTogglingOneChildLeavesOthersAlone() {
        XCTAssertEqual(SaveTicks.toggled([a],ticked:[b],available:available),[a,b])
        XCTAssertEqual(SaveTicks.toggled([b],ticked:[a,b],available:available),[a])
    }
    func testSaveThatStopsBeingAvailableNoLongerCounts() {
        XCTAssertEqual(SaveTicks.state([a,b],ticked:[a,b],available:[b]),.on)
        XCTAssertEqual(SaveTicks.state([a],ticked:[a],available:[b]),.unavailable)
    }
}
