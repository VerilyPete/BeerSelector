import XCTest
@testable import BeerSelectorNative

final class QueuedDrawerTests: XCTestCase {
    private func state(open: Bool = false, queued: Int, identity: String? = "m:s") -> QueuedDrawerState {
        var state = QueuedDrawerState()
        _ = state.reconcile(totalQueued:queued,identity:identity)
        if open { state.toggle() }
        return state
    }

    func testTheDrawerStartsClosedWhenTheFirstBeerIsQueued() {
        var drawer = state(queued:0)
        XCTAssertFalse(drawer.reconcile(totalQueued:1,identity:"m:s"))
        XCTAssertFalse(drawer.open)
    }
    func testTheFirstReconcileIsNotAnAccountChange() {
        var drawer = QueuedDrawerState()
        XCTAssertFalse(drawer.reconcile(totalQueued:2,identity:"m:s"))
    }
    func testAnOpenDrawerStaysOpenWhenAnotherBeerIsQueued() {
        var drawer = state(open:true,queued:2)
        XCTAssertFalse(drawer.reconcile(totalQueued:3,identity:"m:s"),"The first reconcile recorded the account, so this is not an account change")
        XCTAssertTrue(drawer.open)
    }
    func testAClosedDrawerStaysClosedWhenABeerIsQueued() {
        var drawer = state(queued:2)
        _ = drawer.reconcile(totalQueued:3,identity:"m:s")
        XCTAssertFalse(drawer.open)
    }
    func testEmptyingTheQueueClosesTheDrawerForTheNextBeer() {
        var drawer = state(open:true,queued:1)
        _ = drawer.reconcile(totalQueued:0,identity:"m:s")
        _ = drawer.reconcile(totalQueued:1,identity:"m:s")
        XCTAssertFalse(drawer.open)
    }
    func testSwitchingStoreClosesTheDrawerAndReportsTheChange() {
        var drawer = state(open:true,queued:2)
        XCTAssertTrue(drawer.reconcile(totalQueued:2,identity:"m:other"))
        XCTAssertFalse(drawer.open)
    }
    func testAnAccountChangeIsReportedEvenWhenTheDrawerIsClosed() {
        var drawer = state(queued:2)
        XCTAssertTrue(drawer.reconcile(totalQueued:2,identity:"other:s"))
    }
    func testLoggingOutIsAnAccountChange() {
        var drawer = state(open:true,queued:2)
        XCTAssertTrue(drawer.reconcile(totalQueued:0,identity:nil))
        XCTAssertFalse(drawer.open)
    }
    func testAVisitorWhoLogsInIsAnAccountChange() {
        var drawer = state(queued:0,identity:nil)
        XCTAssertTrue(drawer.reconcile(totalQueued:2,identity:"m:s"))
    }

    func testTheHandleNamesTheWholeQueue() {
        XCTAssertEqual(QueuedDrawer.handleTitle(count:3),"QUEUED · 3")
        XCTAssertEqual(QueuedDrawer.spokenLabel(count:3),"Queued beers, 3")
        XCTAssertEqual(QueuedDrawer.spokenValue(open:true),"Expanded")
        XCTAssertEqual(QueuedDrawer.spokenValue(open:false),"Collapsed")
    }

    private func height(_ count: Int, columns: Int, available: CGFloat = 10_000) -> CGFloat {
        QueuedDrawer.bodyHeight(rowHeight:100,count:count,columns:columns,spacing:8,available:available)
    }
    func testOneColumnShowsUpToThreeBeers() {
        XCTAssertEqual(height(1,columns:1),100)
        XCTAssertEqual(height(3,columns:1),316)
        XCTAssertEqual(height(4,columns:1),316)
        XCTAssertEqual(height(5,columns:1),316)
    }
    func testWiderLayoutsShowUpToTwoRows() {
        XCTAssertEqual(height(2,columns:2),100)
        XCTAssertEqual(height(3,columns:2),208)
        XCTAssertEqual(height(5,columns:2),208)
        XCTAssertEqual(height(3,columns:3),100)
        XCTAssertEqual(height(4,columns:3),208)
        XCTAssertEqual(height(7,columns:3),208)
    }
    func testTheDrawerLeavesTheListFortyPercentOfTheSpace() {
        XCTAssertEqual(height(5,columns:1,available:400),208,"240 is the limit; two whole rows fit under it")
        XCTAssertEqual(height(5,columns:1,available:347),208,"208.2 allowed: two rows just fit")
        XCTAssertEqual(height(5,columns:1,available:346),100,"207.6 allowed: the second row would be cut, so one shows")
        XCTAssertEqual(height(1,columns:1,available:400),100)
        XCTAssertEqual(height(5,columns:1,available:527),316,"316.2 allowed: all three fit")
        XCTAssertEqual(height(3,columns:1,available:100),60,"Not even one row fits: the limit itself")
    }
    func testNothingMeasuredOrQueuedHasNoHeight() {
        XCTAssertEqual(height(0,columns:1),0)
        XCTAssertEqual(QueuedDrawer.bodyHeight(rowHeight:0,count:3,columns:1,spacing:8,available:500),0)
        XCTAssertEqual(height(3,columns:1,available:-10),0)
    }

    func testTheScrollCueShowsOnlyWhenCardsRunBelowTheDrawer() {
        XCTAssertFalse(QueuedDrawer.showsMore(gridBottom:316,viewportHeight:316),"Three cards that fit exactly need no cue")
        XCTAssertFalse(QueuedDrawer.showsMore(gridBottom:317,viewportHeight:316))
        XCTAssertTrue(QueuedDrawer.showsMore(gridBottom:317.5,viewportHeight:316))
        XCTAssertFalse(QueuedDrawer.showsMore(gridBottom:200,viewportHeight:316))
    }

    func testAnOpenedCardClosesWhenItsBeerLeavesItsSection() {
        XCTAssertEqual(QueuedDrawer.expansion("a",stillIn:["a","b"]),"a")
        XCTAssertNil(QueuedDrawer.expansion("a",stillIn:["b"]))
        XCTAssertNil(QueuedDrawer.expansion(String?.none,stillIn:["a"]))
    }
}
