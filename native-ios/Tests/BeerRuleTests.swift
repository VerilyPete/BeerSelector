import XCTest
@testable import BeerSelectorNative

final class BeerRuleTests: XCTestCase {
    func testAddedDateIgnoresATastedDate() {
        var beer = Beer(id:"1",name:"Arrived Monday")
        beer.added_date = String(Int(Date(timeIntervalSince1970:1_790_000_000).timeIntervalSince1970)); beer.tasted_date = "11/27/2026"
        XCTAssertEqual(beer.addedDisplayDate,Date(timeIntervalSince1970:1_790_000_000).formatted(date:.abbreviated,time:.omitted))
        XCTAssertEqual(beer.displayDate,"11/27/2026")
        beer.added_date = ""
        XCTAssertEqual(beer.addedDisplayDate,"Unknown date")
    }
    func testMarkupOnlyDescriptionHasNothingToShow() {
        var beer = Beer(id:"1",name:"Blank")
        beer.brew_description = "<p>&nbsp;</p>"
        XCTAssertNil(beer.visibleDescription)
        beer.brew_description = "<p> Hoppy &amp; bright </p>"
        XCTAssertEqual(beer.visibleDescription,"Hoppy & bright")
    }
    func testUntastedIsSetDifferenceNotCountSubtraction() {
        let all = [Beer(id:"1",name:"One"),Beer(id:"2",name:"Two")]
        let tasted = [Beer(id:"1",name:"One"),Beer(id:"elsewhere",name:"Another location")]
        XCTAssertEqual(BeerFilter.untasted(all:all,tasted:tasted).map(\.id),["2"])
    }
    func testMissingABVSortsLastInBothDirections() {
        var a = Beer(id:"a",name:"A"); a.abv = 8
        var b = Beer(id:"b",name:"B"); b.abv = 4
        let unknown = Beer(id:"c",name:"C")
        var filter = BeerFilter(); filter.sort = .abv
        // The unknown row must stay last regardless of the server's input order.
        for input in [[unknown,a,b],[unknown,b,a],[a,unknown,b],[a,b,unknown],[b,unknown,a],[b,a,unknown]] {
            filter.ascending = false
            XCTAssertEqual(filter.apply(input).map(\.id),["a","b","c"],"Input: \(input.map(\.id))")
            filter.ascending = true
            XCTAssertEqual(filter.apply(input).map(\.id),["b","a","c"],"Input: \(input.map(\.id))")
        }
    }
    func testFilterMatchesLocationAndContainer() {
        var beer = Beer(id:"1",name:"Porter"); beer.brewer_loc = "Austin, TX"; beer.brew_container = "Draught"
        var filter = BeerFilter(); filter.search = "austin"; filter.container = .draft
        XCTAssertEqual(filter.apply([beer]).count,1)
        filter.container = .cans; XCTAssertTrue(filter.apply([beer]).isEmpty)
    }
    func testTastedDateSortUsesCalendarDates() {
        var a = Beer(id:"a",name:"A"); a.tasted_date = "12/31/2025"
        var b = Beer(id:"b",name:"B"); b.tasted_date = "01/01/2026"
        XCTAssertEqual(BeerFilter().apply([a,b],tasted:true).map(\.id),["b","a"])
    }
    func testTastedDateSortPreservesTiesAndMissingDateOrder() {
        var older = Beer(id:"older",name:"Older"); older.tasted_date = "12/31/2025"
        var newer = Beer(id:"newer",name:"Newer"); newer.tasted_date = "01/01/2026"
        var same = Beer(id:"same",name:"Same date"); same.tasted_date = older.tasted_date
        let missing = Beer(id:"missing",name:"Missing date")
        var malformed = Beer(id:"malformed",name:"Malformed date"); malformed.tasted_date = "not a date"
        let input = [older,missing,newer,same,malformed]
        var filter = BeerFilter()
        XCTAssertEqual(filter.apply(input,tasted:true).map(\.id),["newer","older","same","missing","malformed"])
        filter.ascending = true
        XCTAssertEqual(filter.apply(input,tasted:true).map(\.id),["missing","malformed","older","same","newer"])
    }

    func testContainerPriority() throws {
        let beer = try Beer(row:["id":"1","brew_name":"Flight","brew_container":"16 oz draft","brew_style":"Lager","abv":"9"])
        XCTAssertEqual(beer.container_type,"flight")
        let bottle = try Beer(row:["id":"2","brew_name":"Flight","brew_container":"Bottle"])
        XCTAssertEqual(bottle.container_type,"bottle")
        let size = try Beer(row:["id":"3","brew_name":"Strong","brew_container":"16 oz draft","abv":"9"])
        XCTAssertEqual(size.container_type,"pint")
    }
    func testMalformedPayloadDoesNotBecomeEmptySnapshot() throws {
        XCTAssertThrowsError(try BeerAPI.parseBeers(Data(#"[{}, {"brewInStock": "broken"}]"#.utf8)))
        XCTAssertThrowsError(try BeerAPI.parseBeers(Data(#"[{}, {"brewInStock": []}]"#.utf8)))
        XCTAssertThrowsError(try BeerAPI.parseBeers(Data(#"[{}, {"tasted_brew_current_round": {}}]"#.utf8),tasted:true))
        XCTAssertTrue(try BeerAPI.parseBeers(Data(#"[{}, {"tasted_brew_current_round": []}]"#.utf8),tasted:true).isEmpty)
        XCTAssertThrowsError(try BeerAPI.parseRewards(Data(#"[{},{},{"reward":"broken"}]"#.utf8)))
        XCTAssertTrue(try BeerAPI.parseRewards(Data(#"[{},{},{"reward":[]}]"#.utf8)).isEmpty)
    }
    func testProxyNormalizationAndNullABV() throws {
        let data = Data(#"{"beers":[{"id":"1","brew_name":"Test","enriched_abv":5.2,"enrichment_source":"description-fallback"},{"id":"2","brew_name":"Unknown","enriched_abv":null}]}"#.utf8)
        let beers = try BeerAPI.parseBeers(data,proxy:true)
        XCTAssertEqual(beers[0].abv,5.2); XCTAssertEqual(beers[0].enrichment_source,"description"); XCTAssertNil(beers[1].abv)
    }
    func testSaucerEscapedQuotesAreRemovedFromNamesAndBrewers() throws {
        let taplist = Data(#"[{},{"brewInStock":[{"id":"21905936","brew_name":"New Holland Dragon\\'s Milk Reserve - Triple Mash Stout (BTL)","brewer":"Brasserie D\\'achouffe"},{"id":"2","brew_name":"The \\\"Big\\\" Ale"}]}]"#.utf8)
        let beers = try BeerAPI.parseBeers(taplist)
        XCTAssertEqual(beers.map(\.brew_name),["New Holland Dragon's Milk Reserve - Triple Mash Stout (BTL)",#"The "Big" Ale"#])
        XCTAssertEqual(beers[0].brewer,"Brasserie D'achouffe")
        let tasted = Data(#"[{},{"tasted_brew_current_round":[{"id":"7242660","brew_name":"New Holland Dragon's Milk Reserve - Triple Mash Stout"},{"id":"21905936","brew_name":"New Holland Dragon\\'s Milk Reserve - Triple Mash Stout (BTL)"}]}]"#.utf8)
        XCTAssertEqual(try BeerAPI.parseBeers(tasted,tasted:true).map(\.brew_name),["New Holland Dragon's Milk Reserve - Triple Mash Stout","New Holland Dragon's Milk Reserve - Triple Mash Stout (BTL)"])
        let queue = #"<h2 class="brewName mb-0">New Holland Dragon\'s Milk Reserve - Triple Mash Stout (BTL)<div class="brew_added_date">Nov 06, 2026 @ 03:50:47pm</div></h2><a href="deleteQueuedBrew.php?cid=9">Delete</a>"#
        XCTAssertEqual(try BeerAPI.parseQueue(Data(queue.utf8)).map(\.name),["New Holland Dragon's Milk Reserve - Triple Mash Stout (BTL)"])
    }
    func testBeersSavedBeforeNameCleanupLoadClean() throws {
        let saved = try Beer(row:["id":"1","brew_name":#"Dragon\'s  Milk "#,"brewer":#"Green\'s Gluten-free Beers"#])
        XCTAssertEqual(saved.brew_name,"Dragon's Milk"); XCTAssertEqual(saved.brewer,"Green's Gluten-free Beers")
    }
    func testNamesThatNeedNoRepairAreUnchanged() throws {
        for name in [#"AC\DC Lager"#,"Green's Gluten Free Tripel Ale (CAN)","Mystery Beer (CAN/BTL)","(512) Helles Lager","Eureka Heights Un Poquito Más"] {
            XCTAssertEqual(try Beer(row:["id":"1","brew_name":name]).brew_name,name)
        }
    }
    func testQueueParserRecoversMissingDateAndRejectsUnrecognizedOrPartialPages() throws {
        let html = #"<h3 class='brewName'>Undated Beer</h3><a href='deleteQueuedBrew.php?cid=42'>Delete</a>"#
        XCTAssertEqual(try BeerAPI.parseQueue(Data(html.utf8)),[QueueEntry(id:"42",name:"Undated Beer",date:"Date unavailable")])
        let changedDate = #"<h3 class='brewName'>Undated Beer<div class='changed-date'>Yesterday</div></h3><a href='deleteQueuedBrew.php?cid=42'>Delete</a>"#
        XCTAssertEqual(try BeerAPI.parseQueue(Data(changedDate.utf8)),[QueueEntry(id:"42",name:"Undated Beer",date:"Date unavailable")])
        for bad in ["<html>Service unavailable</html>", "<html></html>", html + "<h3 class='brewName'>Broken row</h3>", "<input TYPE='password'>"] {
            XCTAssertThrowsError(try BeerAPI.parseQueue(Data(bad.utf8)))
        }
        XCTAssertEqual(try BeerAPI.parseQueue(Data("<p>No beers currently in your queue.</p>".utf8)),[])
    }

    func testReportedLiveEmptyQueueWording() throws {
        // Exact visible wording reported by the user; markup variants are synthetic.
        for html in ["No brew in queue", "<p>No brew in queue</p>", "<div>No <strong>brew</strong> in\n queue</div>"] {
            XCTAssertEqual(try BeerAPI.parseQueue(Data(html.utf8)),[])
        }
        for html in [
            #"<input type="password"><p>No brew in queue</p>"#,
            #"<h3 class="brewName">Unreadable beer</h3><p>No brew in queue</p>"#,
            #"<a href="deleteQueuedBrew.php?cid=42">Delete</a><p>No brew in queue</p>"#
        ] {
            XCTAssertThrowsError(try BeerAPI.parseQueue(Data(html.utf8)))
        }
    }

    func testEmptyQueueRecognitionIgnoresTemplateCodeAndHTMLSpacing() throws {
        let html = #"""
        <html><head><style>.brewName { color: white; }</style></head><body>
        <script>const deletePath = 'deleteQueuedBrew.php'; const template = '<h3 class="brewName">Example</h3>';</script>
        <p>No beers <strong>currently</strong> in your
        queue.</p>
        </body></html>
        """#
        XCTAssertEqual(try BeerAPI.parseQueue(Data(html.utf8)),[])
        let scriptOnly = #"<html><script>const text = 'No beers currently in your queue.';</script><p>Service unavailable</p></html>"#
        XCTAssertThrowsError(try BeerAPI.parseQueue(Data(scriptOnly.utf8)))
    }

    func testQueueCardRedesignPreservesNamesDatesAndDeleteIDs() throws {
        // Markup from the live October 2026 queue redesign; member data replaced.
        let html = #"""
        <div class="accordion" id="beerListContainer">
            <div class="card beer-card queue-card">
                <div class="beer-card-header">
                    <h2 class="brewName mb-0">A &amp; B (CAN)<div class="brew_added_date">Oct 05, 2026 @ 10:07:48pm</div></h2>
                </div>
                <div class="queue-actions">
                    <a href="deleteQueuedBrew.php?cid=101"><button class="queue-delete-btn">× Delete</button></a>
                </div>
            </div>
            <div class="card beer-card queue-card">
                <div class="beer-card-header">
                    <h2 class="brewName mb-0">Example Oktoberfest<div class="brew_added_date">Oct 05, 2026 @ 09:21:29pm</div></h2>
                </div>
                <div class="queue-actions">
                    <a href="deleteQueuedBrew.php?cid=102"><button class="queue-delete-btn">× Delete</button></a>
                </div>
            </div>
        </div>
        """#
        let expected = [
            QueueEntry(id:"101",name:"A & B (CAN)",date:"Oct 05, 2026 @ 10:07:48pm"),
            QueueEntry(id:"102",name:"Example Oktoberfest",date:"Oct 05, 2026 @ 09:21:29pm")
        ]
        XCTAssertEqual(try BeerAPI.parseQueue(Data(html.utf8)),expected)
        let legacy = html.replacingOccurrences(of:"<h2",with:"<h3").replacingOccurrences(of:"</h2>",with:"</h3>")
        XCTAssertEqual(try BeerAPI.parseQueue(Data(legacy.utf8)),expected)
        for malformed in [
            html.replacingOccurrences(of:"</h2>",with:"</h3>"),
            html.replacingOccurrences(of:"<a href=\"deleteQueuedBrew.php?cid=102\">",with:"<a>"),
            html.replacingOccurrences(of:"cid=102",with:"cid=101"),
            html + #"<h2 class="brewName mb-0">Incomplete row"#
        ] {
            XCTAssertThrowsError(try BeerAPI.parseQueue(Data(malformed.utf8)))
        }
    }

    func testQueueHTMLAndFormEscaping() throws {
        let html = #"<h3 class="brewName">A &amp; B (Draft)<div class="brew_added_date">Sep 10, 2026</div></h3><a href="deleteQueuedBrew.php?cid=123">Delete</a>"#
        let queue = try BeerAPI.parseQueue(Data(html.utf8))
        XCTAssertEqual(queue,[QueueEntry(id:"123",name:"A & B (Draft)",date:"Sep 10, 2026")])
        XCTAssertEqual(String(decoding:BeerAPI.form(["name":"A&B + 5%"]),as:UTF8.self),"name=A%26B%20%2B%205%25")
    }
    func testTrustChecksRejectLookalikesAndQuerySpoofing() {
        let c = APIConfiguration()
        XCTAssertTrue(c.trustedLogin(URL(string:"https://tapthatapp.beerknurd.com/member-dash.php")!))
        XCTAssertFalse(c.trustedLogin(URL(string:"https://tapthatapp.beerknurd.com.evil.test/member-dash.php")!))
        XCTAssertFalse(c.trustedLogin(URL(string:"http://tapthatapp.beerknurd.com/member-dash.php")!))
        XCTAssertFalse(APIConfiguration.dataURL(URL(string:"https://evil.test/bk-member-json.php?uid=1")!))
        XCTAssertTrue(APIConfiguration.dataURL(URL(string:"https://fsbs.beerknurd.com/bk-member-json-2026.php?uid=1")!))
        XCTAssertTrue(APIConfiguration.dataURL(URL(string:"https://fsbs.beerknurd.com/bk-store-json-2026.php?sid=1")!))
        XCTAssertFalse(APIConfiguration.dataURL(URL(string:"https://evil.test/bk-member-json-2026.php?uid=1")!))
        XCTAssertTrue(APIConfiguration.dataURL(URL(string:"https://fsbs.beerknurd.com/bk-member-json-2027.php?uid=1")!),"A future year's endpoint must not need an app update")
        XCTAssertTrue(APIConfiguration.dataURL(URL(string:"https://fsbs.beerknurd.com/bk-store-json-2031.php?sid=1")!))
        for path in ["bk-member-json-27.php","bk-member-json-20266.php","bk-member-json-abcd.php","bk-other-json-2027.php","x/bk-store-json-2027.php"] {
            XCTAssertFalse(APIConfiguration.dataURL(URL(string:"https://fsbs.beerknurd.com/" + path + "?uid=1")!),path)
        }
        XCTAssertFalse(APIConfiguration.dataURL(URL(string:"https://evil.test/bk-store-json-2027.php?sid=1")!))
    }
    func testMemberPayloadWithBadgesStillYieldsTastingsAndRewards() throws {
        let data = Data(#"[{"member":{}},{"badges":[{"name":"Badge"}]},{"tasted_brew_current_round":[{"id":"t","brew_name":"Tasted"}]},{"reward":[{"reward_id":"r","reward_type":"Plate Party","redeemed":"1"}]}]"#.utf8)
        XCTAssertEqual(try BeerAPI.parseBeers(data,tasted:true).map(\.id),["t"])
        XCTAssertEqual(try BeerAPI.parseRewards(data).map(\.id),["r"])
        XCTAssertEqual(try BeerAPI.parseRewards(data).first?.redeemed,true)
    }
    func testDescriptionABVChoosesGlassWithoutBecomingAuthoritativeABV() throws {
        let beer = try Beer(row:["id":"1","brew_name":"Strong ale","brew_container":"Draft","brew_description":"<p>9.5% ABV</p>"])
        XCTAssertEqual(beer.inferredContainer,"tulip")
        XCTAssertNil(beer.abv,"Description-derived ABV must not enter the persisted ABV field")
    }

    func testEqualSortKeysPreserveUpstreamOrder() {
        var filter = BeerFilter()
        filter.sort = .abv
        let beers = [Beer(id:"third",name:"Third"),Beer(id:"first",name:"First"),Beer(id:"second",name:"Second")]
        for ascending in [false,true] {
            filter.ascending = ascending
            XCTAssertEqual(filter.apply(beers).map(\.id),["third","first","second"])
        }
    }
    private func arrival(_ added: String, now: Date) -> String? {
        var calendar = Calendar(identifier:.gregorian); calendar.timeZone = TimeZone(identifier:"America/Chicago")!
        var beer = Beer(id:"1",name:"One"); beer.added_date = added
        return beer.arrivalLabel(relativeTo:now,calendar:calendar)
    }
    func testArrivalLabelCountsCalendarDaysAcrossTheDaylightSavingChange() {
        // Now is 2026-11-02 09:00 Central; daylight saving ended on 2026-11-01.
        let now = Date(timeIntervalSince1970:1_793_631_600)
        XCTAssertEqual(arrival("1793599200",now:now),"Added today")
        XCTAssertEqual(arrival("1793599199",now:now),"Added yesterday")
        XCTAssertEqual(arrival("1793509200",now:now),"Added yesterday")
        XCTAssertEqual(arrival("1793509199",now:now),"Added 2 days ago")
        XCTAssertEqual(arrival("1793466000",now:now),"Added 2 days ago")
        XCTAssertEqual(arrival("1793120400",now:now),"Added 6 days ago")
    }
    func testArrivalLabelUsesTheDateOnceAWeekHasPassed() {
        let now = Date(timeIntervalSince1970:1_793_631_600)
        let added = Date(timeIntervalSince1970:1_793_034_000)
        XCTAssertEqual(arrival("1793034000",now:now),"Added " + added.formatted(date:.abbreviated,time:.omitted))
    }
    func testArrivalLabelTreatsClockSkewAsToday() {
        XCTAssertEqual(arrival("1793728800",now:Date(timeIntervalSince1970:1_793_631_600)),"Added today")
    }
    func testArrivalLabelIsAbsentWithoutAUsableDate() {
        let now = Date(timeIntervalSince1970:1_793_631_600)
        // 1793772000 is 2026-11-04 00:00 Central, two store days ahead; larger values overflow calendar arithmetic.
        for added in ["","0","-5","not a date","nan","inf","1e100","1793772000"] { XCTAssertNil(arrival(added,now:now),"Input: \(added)") }
    }
    func testRecentArrivalsKeepsTheLastSevenStoreDaysNewestFirst() {
        var calendar = Calendar(identifier:.gregorian); calendar.timeZone = TimeZone(identifier:"America/Chicago")!
        // Now is 2026-11-02 09:00 Central; 2026-10-27 00:00 starts the oldest included day.
        let now = Date(timeIntervalSince1970:1_793_631_600)
        let beers = [("week-old","1793077199"),("six-days","1793077200"),("today","1793599200"),("unknown",""),("yesterday","1793599199"),("future","1793728800"),("overflow","1e100")].map { id,added in
            var beer = Beer(id:id,name:id); beer.added_date = added; return beer
        }
        XCTAssertEqual(BeerFilter.recentArrivals(beers,relativeTo:now,calendar:calendar).map(\.id),["future","today","yesterday","six-days"])
    }
}

final class MilestoneFillTests: XCTestCase {
    func testEachBoxFillsAcrossItsOwnFiftyBeerBand() {
        let fills = { (count:Int) in [50,100,150,200].map { MilestoneProgress.fill(count:count,milestone:$0) } }
        XCTAssertEqual(fills(0),[0,0,0,0])
        XCTAssertEqual(fills(73),[1,0.46,0,0])
        XCTAssertEqual(fills(150),[1,1,1,0])
        XCTAssertEqual(fills(260),[1,1,1,1])
    }
    func testSpokenPercentRoundsInsteadOfTruncating() {
        XCTAssertEqual(MilestoneProgress.percent(count:29,milestone:50),58)
        XCTAssertEqual(MilestoneProgress.percent(count:179,milestone:200),58)
    }
}
