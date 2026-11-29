import XCTest
import Combine
@testable import BeerSelectorNative

final class MissedCreditModelTests: XCTestCase {
    private final class Upstream {
        var queue: [(id: String, name: String, date: String)] = []
        var tasted: [String] = []
        var deleted: [String] = []
        var adds = 0
        var failQueueReads = false
        /// The row Saucer shows after an add; nil while Saucer lags.
        var addedRow: (id: String, name: String, date: String)?
    }
    private func at(_ month: Int, _ day: Int, _ hour: Int) -> Date {
        Calendar.current.date(from:DateComponents(year:2026,month:month,day:day,hour:hour))!
    }
    @MainActor private func withModel(_ body: (AppModel, BeerDatabase, Upstream) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let key = "missed_credit_test_" + UUID().uuidString
        let credentials = CredentialStore(prefix:key,sessionStorageKey:key + "_session")
        let upstream = Upstream()
        let fixture = HTTPFixture()
        fixture.handler = { request in
            switch request.url!.path {
            case "/memberQueues.php":
                if upstream.failQueueReads { throw URLError(.networkConnectionLost) }
                guard !upstream.queue.isEmpty else { return (200,Data("<p>No beers currently in your queue.</p>".utf8)) }
                let rows = upstream.queue.map { #"<h3 class="brewName">\#($0.name)<div class="brew_added_date">\#($0.date)</div></h3><a href="deleteQueuedBrew.php?cid=\#($0.id)">Delete</a>"# }
                return (200,Data(rows.joined().utf8))
            case "/deleteQueuedBrew.php":
                let id = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems?.first { $0.name == "cid" }?.value ?? ""
                upstream.deleted.append(id); upstream.queue.removeAll { $0.id == id }
                return (200,Data())
            case "/addToQueue.php":
                upstream.adds += 1
                if let row = upstream.addedRow { upstream.queue.insert(row,at:0) }
                return (200,Data())
            case "/bk-store-json.php": return (200,Data("[]".utf8))
            case "/bk-member-json.php":
                let tasted = upstream.tasted.enumerated().map { #"{"id":"t\#($0.offset)","brew_name":"\#($0.element)","tasted_date":"10/25/2026"}"# }
                return (200,Data(#"[{},{"tasted_brew_current_round":[\#(tasted.joined(separator:","))]},{"reward":[]}]"#.utf8))
            case "/member-dash.php":
                return (200,Data("https://fsbs.beerknurd.com/bk-member-json.php?uid=2 https://fsbs.beerknurd.com/bk-store-json.php?sid=2".utf8))
            case "/logout.php": return (200,Data())
            default: throw URLError(.unsupportedURL)
            }
        }
        var configuration = APIConfiguration()
        configuration.enrichmentURL = nil; configuration.enrichmentKey = nil
        let model = AppModel(api:fixture.api(configuration:configuration),credentials:credentials,monitorConnectivity:false)
        let db = try BeerDatabase(url:folder.appendingPathComponent("beers.db"))
        model.db = db
        model.activityUpdate = { _,_ in }; model.activityCleanup = {}; model.webCookieCleanup = {}
        let member = MemberSession(memberId:"1",storeId:"1",storeName:"Fixture",sessionId:"session")
        model.session = member
        try credentials.save(session:member,cookies:[:])
        try db.setPreference("all_beers_api_url","https://fsbs.beerknurd.com/bk-store-json.php?sid=1")
        try db.setPreference("my_beers_api_url","https://fsbs.beerknurd.com/bk-member-json.php?uid=1")
        defer { fixture.handler = nil; try? credentials.clear(); try? FileManager.default.removeItem(at:folder) }
        try await body(model,db,upstream)
    }

    // MARK: Resolving queue rows to taplist beers by exact name

    @MainActor private func taplistIDs(_ model: AppModel) -> Set<String> { Set(model.allBeers.map(\.id)) }
    @MainActor private func hiddenFromFinder(_ model: AppModel) -> Set<String> { taplistIDs(model).subtracting(model.untasted.map(\.id)) }
    @MainActor private func excludedFromSuggestions(_ model: AppModel) -> Set<String> { model.recommendationExcludedIDs.intersection(taplistIDs(model)) }

    @MainActor func testQueuedBeerWithNestedNamesHidesOnlyThatBeer() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"d1",name:"Duvel"),Beer(id:"d2",name:"Duvel 666"),Beer(id:"d3",name:"Duvel 666 (BTL)"),Beer(id:"d4",name:"Duvel (BTL)")]
            upstream.queue = [("1","Duvel 666 (BTL)","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            XCTAssertEqual(self.hiddenFromFinder(model),["d3"])
            XCTAssertEqual(self.excludedFromSuggestions(model),["d3"])
        }
    }
    @MainActor func testQueueNameThatDiffersOnlyInCaseHidesItsBeer() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"1",name:"Bell's Two Hearted"),Beer(id:"2",name:"Lone Star Lager")]
            upstream.queue = [("1","  bell's TWO hearted ","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            XCTAssertEqual(self.hiddenFromFinder(model),["1"])
            XCTAssertEqual(self.excludedFromSuggestions(model),["1"])
        }
    }
    @MainActor func testPaddedCopyOfAnExactNameStillHidesItsBeer() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"1",name:"Bell's Two Hearted")]
            upstream.queue = [("1","   Bell's Two Hearted   ","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            XCTAssertEqual(self.hiddenFromFinder(model),["1"])
        }
    }
    @MainActor func testWebsiteQueuedBeerWithAUniqueNameStaysHidden() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"1",name:"Altstadt Peach Radler"),Beer(id:"2",name:"Clausthaler Classic N/A (BTL)")]
            upstream.queue = [("2678056","Clausthaler Classic N/A (BTL)","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            XCTAssertEqual(self.hiddenFromFinder(model),["2"])
            XCTAssertEqual(model.queuedBeerIDs,["2"])
        }
    }
    @MainActor func testNameSharedByTwoTaplistBeersResolvesToNeither() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"a",name:"Piraat"),Beer(id:"b",name:"piraat "),Beer(id:"c",name:"Piraat (BTL)")]
            upstream.queue = [("1","Piraat","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            XCTAssertEqual(self.hiddenFromFinder(model),[])
            XCTAssertEqual(self.excludedFromSuggestions(model),[])
            let resolution = QueueNames.resolve(queue:model.queue,taplist:model.allBeers)
            XCTAssertNil(resolution.beer(for:"1"))
            XCTAssertEqual(resolution.ids,[])
        }
    }
    @MainActor func testNamesThatDifferOnlyByUnicodeCaseFoldingAreOneName() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"w",name:"Weißbier"),Beer(id:"x",name:"Other")]
            upstream.queue = [("1","WEISSBIER","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            XCTAssertEqual(self.hiddenFromFinder(model),["w"])
            model.allBeers.append(Beer(id:"W",name:"WEISSBIER"))
            XCTAssertEqual(self.hiddenFromFinder(model),[],"Weißbier and WEISSBIER share one folded name, so the row is ambiguous")
        }
    }
    @MainActor func testTaplistChangeAloneReresolvesTheQueueWithoutANewRead() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("1","Late Arrival","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            let validation = model.recommendationSnapshot.queueValidation
            XCTAssertNotNil(validation)
            model.allBeers = [Beer(id:"late",name:"Late Arrival"),Beer(id:"other",name:"Other")]
            XCTAssertEqual(self.hiddenFromFinder(model),["late"],"A row read before its beer loads hides it once the taplist arrives")
            model.allBeers.append(Beer(id:"twin",name:"Late Arrival"))
            XCTAssertEqual(self.hiddenFromFinder(model),[],"A second beer with the same name makes the row ambiguous")
            XCTAssertEqual(model.recommendationSnapshot.queueValidation,validation,"Only a queue read certifies queue freshness")
        }
    }
    @MainActor func testAmbiguousRowAfterACheckInHidesNeitherBeer() async throws {
        try await withModel { model,db,upstream in
            let a = Beer(id:"a",name:"Piraat"), b = Beer(id:"b",name:"Piraat")
            try db.replaceBeers([a,b]); try model.reload()
            upstream.addedRow = ("9001","Piraat","Nov 28, 2026 @ 04:44:28pm")
            await model.checkIn(a)
            XCTAssertEqual(upstream.adds,1)
            XCTAssertEqual(model.queue.map(\.id),["9001"])
            XCTAssertEqual(self.hiddenFromFinder(model),[],"The fresh read clears the acceptance and the shared name resolves to neither beer")
            XCTAssertEqual(self.excludedFromSuggestions(model),[])
        }
    }
    @MainActor func testJustQueuedBeerStaysHiddenUntilTheNextSuccessfulRead() async throws {
        try await withModel { model,db,upstream in
            let beer = Beer(id:"a",name:"Altstadt Peach Radler")
            try db.replaceBeers([beer,Beer(id:"b",name:"Other")]); try model.reload()
            upstream.failQueueReads = true
            await model.checkIn(beer)
            XCTAssertEqual(upstream.adds,1)
            XCTAssertEqual(self.hiddenFromFinder(model),["a"],"A successful add hides the beer at once")
            await model.refreshQueue()
            XCTAssertEqual(self.hiddenFromFinder(model),["a"],"A failed read keeps it hidden")
            upstream.failQueueReads = false
            await model.refreshQueue()
            XCTAssertEqual(self.hiddenFromFinder(model),[],"The next successful read replaces it, as today")
        }
    }
    @MainActor func testEnteringAMockSessionForgetsTheRealAccountsJustQueuedBeer() async throws {
        try await withModel { model,db,upstream in
            let beer = Beer(id:"real-beer",name:"Real Beer")
            try db.replaceBeers([beer]); try model.reload()
            upstream.failQueueReads = true
            await model.checkIn(beer)
            XCTAssertTrue(model.queuedBeerIDs.contains("real-beer"))
            try model.loadPreviewFixtures(arguments:["--preview-fixtures"])
            XCTAssertFalse(model.queuedBeerIDs.contains("real-beer"))
            XCTAssertEqual(self.hiddenFromFinder(model),["1"])
        }
    }
    @MainActor func testAMockSessionThatFailsToSeedLeavesTheRealAccountWhole() async throws {
        try await withModel { model,db,upstream in
            try db.replaceBeers([Beer(id:"real-beer",name:"Real Beer")]); try model.reload()
            upstream.queue = [("7","Real Beer","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            let realSession = try XCTUnwrap(model.session)
            let freshness = try XCTUnwrap(model.recommendationSnapshot.queueValidation)
            XCTAssertEqual(model.queuedBeerIDs,["real-beer"])
            try self.stagePreviewDatabase("CREATE TRIGGER refuse_seed BEFORE INSERT ON allbeers BEGIN SELECT RAISE(ABORT,'seed refused'); END")
            XCTAssertThrowsError(try model.loadPreviewFixtures(arguments:["--preview-fixtures"]))
            XCTAssertEqual(model.session,realSession,"The mock member never takes over beside the real member's queue")
            XCTAssertFalse(model.previewFixtures)
            XCTAssertTrue(model.db === db,"The real member's database stays in use")
            XCTAssertEqual(model.allBeers.map(\.id),["real-beer"])
            XCTAssertEqual(model.queuedBeerIDs,["real-beer"])
            XCTAssertEqual(model.recommendationSnapshot.queueValidation,freshness,"In-flight work and queue freshness survive too")
        }
    }
    @MainActor func testTheMockMemberIsNeverPublishedBesideTheRealMembersData() async throws {
        try await withModel { model,db,upstream in
            try db.replaceBeers([Beer(id:"real-beer",name:"Real Beer")]); try model.reload()
            try db.enqueue(type:"CHECK_IN_BEER",payload:["beerId":"real-beer","memberId":"1","storeId":"1"]); try model.reload()
            upstream.queue = [("7","Real Beer","Nov 28, 2026 @ 04:44:28pm")]
            await model.refreshQueue()
            XCTAssertFalse(model.queue.isEmpty); XCTAssertFalse(model.operations.isEmpty)
            let preview = FileManager.default.temporaryDirectory.appendingPathComponent("native-preview")
            try? FileManager.default.removeItem(at:preview)
            defer { try? FileManager.default.removeItem(at:preview) }
            var seenWithMockMember: [[String]] = []
            let watch = model.$session.sink { next in
                if next?.memberId == "preview" {
                    seenWithMockMember.append(model.allBeers.map(\.id) + model.queue.map(\.id) + model.operations.map(\.id) + model.queuedBeerIDs.sorted())
                }
            }
            defer { watch.cancel() }
            try model.loadPreviewFixtures(arguments:["--preview-fixtures"])
            XCTAssertEqual(seenWithMockMember,[[]],"The mock member never arrives beside the real member's taplist, queue or operations")
        }
    }
    @MainActor func testAMockSessionWhoseSavedStateIsUnreadableKeepsNoneOfTheRealAccount() async throws {
        try await withModel { model,db,_ in
            try db.enqueue(type:"CHECK_IN_BEER",payload:["beerId":"real-beer","memberId":"1","storeId":"1"]); try model.reload()
            XCTAssertEqual(model.operations.count,1)
            try self.stagePreviewDatabase("INSERT INTO operation_queue(id,type,payload,timestamp,status) VALUES('unreadable','CHECK_IN_BEER','not json',0,'pending')")
            XCTAssertThrowsError(try model.loadPreviewFixtures(arguments:["--preview-fixtures"]))
            XCTAssertEqual(model.session?.memberId,"preview")
            XCTAssertEqual(model.operations.map(\.id),[],"The real member's saved operations never sit under the mock member")
        }
    }
    @MainActor func testAFirstRunFixtureWhoseSavedStateIsUnreadableStillHasNoAccount() async throws {
        try await withModel { model,_,_ in
            try self.stagePreviewDatabase("INSERT INTO operation_queue(id,type,payload,timestamp,status) VALUES('unreadable','CHECK_IN_BEER','not json',0,'pending')")
            XCTAssertThrowsError(try model.loadPreviewFixtures(arguments:["--preview-fixtures","--preview-session","first-run"]))
            XCTAssertNil(model.session)
        }
    }
    @MainActor func testAPreviewLaunchThatFailsToSeedStaysOffline() async throws {
        try self.stagePreviewDatabase("CREATE TRIGGER refuse_seed BEFORE INSERT ON allbeers BEGIN SELECT RAISE(ABORT,'seed refused'); END")
        let model = AppModel(monitorConnectivity:false)
        await model.start(arguments:["--preview-fixtures"])
        XCTAssertNotNil(model.error)
        XCTAssertTrue(model.previewMode,"Logout and reset never reach the real Keychain from a failed preview launch")
    }
    /// Prepares the preview database before a fixture load, e.g. to make seeding or reading fail.
    @MainActor private func stagePreviewDatabase(_ sql: String) throws {
        let preview = FileManager.default.temporaryDirectory.appendingPathComponent("native-preview")
        try? FileManager.default.removeItem(at:preview)
        addTeardownBlock { try? FileManager.default.removeItem(at:preview) }
        let staged = try BeerDatabase(url:preview.appendingPathComponent("beers.db"))
        try staged.execute(sql)
    }
    @MainActor func testEveryIdenticalReadAdvancesFreshnessAndReachesTheLogAndActivity() async throws {
        try await withModel { model,db,upstream in
            model.allBeers = [Beer(id:"1",name:"Bell's Two Hearted")]
            upstream.queue = [("7","Not On Tap","Nov 28, 2026 @ 04:44:28pm")]
            var activity: [[QueueEntry]] = []
            model.activityUpdate = { _,queue in activity.append(queue) }
            await model.refreshQueue()
            let first = model.recommendationSnapshot.queueValidation
            try db.forgetCreditLog()
            await model.refreshQueue()
            let second = model.recommendationSnapshot.queueValidation
            XCTAssertNotNil(first); XCTAssertNotNil(second); XCTAssertNotEqual(first,second)
            XCTAssertEqual(try db.creditLog(account:try XCTUnwrap(model.recommendationAccount)).map(\.id),["7"])
            XCTAssertEqual(activity.map { $0.map(\.id) },[["7"],["7"]])
        }
    }
    @MainActor func testFailedCheckInStaysInTheFinderAndOutOfSuggestions() async throws {
        try await withModel { model,db,_ in
            try db.replaceBeers([Beer(id:"a",name:"Needs Review")]); try model.reload()
            try db.enqueue(type:"CHECK_IN_BEER",payload:["beerId":"a","beerName":"Needs Review","memberId":"1","storeId":"1","storeName":"Fixture"])
            try db.execute("UPDATE operation_queue SET status='failed'"); try model.reload()
            XCTAssertEqual(model.untasted.map(\.id),["a"])
            XCTAssertEqual(self.excludedFromSuggestions(model),["a"])
        }
    }

    // MARK: The Beerfinder's queued group

    @MainActor func testQueuedGroupListsResolvedBeersInQueueOrderOnceEach() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"a",name:"Alpha"),Beer(id:"b",name:"Bravo"),Beer(id:"c",name:"Charlie")]
            upstream.queue = [("30","Bravo","Nov 28, 2026 @ 05:00:00pm"),("20","Not On Tap","Nov 28, 2026 @ 04:50:00pm"),
                              ("15","Alpha","Nov 28, 2026 @ 04:45:00pm"),("10","Bravo","Nov 28, 2026 @ 04:40:00pm")]
            await model.refreshQueue()
            XCTAssertEqual(model.queuedFinderBeers.map(\.beer.id),["b","a"])
            XCTAssertEqual(model.queuedFinderBeers.map(\.position),["01","03"],"Positions match the Queue screen's numbering")
            XCTAssertEqual(model.untasted.map(\.id),["c"])
            let finder = model.finderBeers
            XCTAssertEqual(finder.queued,model.queuedFinderBeers,"One resolution serves both Beerfinder sections")
            XCTAssertEqual(finder.toDiscover.map(\.id),["c"])
        }
    }
    @MainActor func testDeletingAQueuedCardRemovesTheRowItShows() async throws {
        try await withModel { model,db,upstream in
            try db.replaceBeers([Beer(id:"a",name:"Alpha"),Beer(id:"b",name:"Bravo")]); try model.reload()
            upstream.queue = [("30","Bravo","Nov 28, 2026 @ 05:00:00pm"),("10","Alpha","Nov 28, 2026 @ 04:40:00pm"),("5","Bravo","Nov 28, 2026 @ 04:30:00pm")]
            await model.refreshQueue()
            XCTAssertEqual(model.queuedFinderBeers.map(\.entry?.id),["30","10"],"Each card carries the row whose position it shows")
            let bravo = try XCTUnwrap(model.queuedFinderBeers.first?.entry)
            await model.deleteQueueEntry(bravo)
            XCTAssertEqual(upstream.deleted,["30"])
            XCTAssertEqual(model.queuedFinderBeers.map(\.beer.id),["a","b"],"Bravo's older row keeps it queued, now second")
            XCTAssertEqual(model.queuedFinderBeers.map(\.position),["01","02"])
        }
    }
    @MainActor func testJustQueuedBeerJoinsTheGroupBeforeItsRowAppears() async throws {
        try await withModel { model,db,upstream in
            let beer = Beer(id:"a",name:"Altstadt Peach Radler")
            try db.replaceBeers([beer,Beer(id:"b",name:"Bravo")]); try model.reload()
            upstream.queue = [("5","Bravo","Nov 28, 2026 @ 04:40:00pm")]
            await model.refreshQueue()
            upstream.failQueueReads = true
            await model.checkIn(beer)
            XCTAssertEqual(model.queuedFinderBeers.map(\.beer.id),["a","b"],"The newest beer leads, as Saucer lists it")
            XCTAssertEqual(model.queuedFinderBeers.map(\.position),["NEW","01"])
            XCTAssertEqual(model.queuedFinderBeers.map(\.entry?.id),[nil,"5"],"A NEW card has no Saucer row to delete yet")
        }
    }
    @MainActor func testSeveralJustQueuedBeersLeadNewestFirst() async throws {
        try await withModel { model,db,upstream in
            let first = Beer(id:"a",name:"Alpha"), second = Beer(id:"b",name:"Bravo")
            try db.replaceBeers([first,second]); try model.reload()
            upstream.failQueueReads = true
            await model.checkIn(first)
            await model.checkIn(second)
            XCTAssertEqual(model.queuedFinderBeers.map(\.beer.id),["b","a"])
        }
    }
    @MainActor func testJustQueuedCardKeepsItsIdentityWhenItsRowArrives() async throws {
        try await withModel { model,db,upstream in
            let beer = Beer(id:"a",name:"Alpha")
            try db.replaceBeers([beer,Beer(id:"b",name:"Bravo")]); try model.reload()
            upstream.failQueueReads = true
            await model.checkIn(beer)
            let card = try XCTUnwrap(model.queuedFinderBeers.first)
            XCTAssertEqual(card.position,"NEW")
            upstream.failQueueReads = false
            upstream.queue = [("77","Alpha","Nov 28, 2026 @ 05:00:00pm")]
            await model.refreshQueue()
            XCTAssertEqual(model.queuedFinderBeers.map(\.position),["01"])
            XCTAssertEqual(model.queuedFinderBeers.map(\.id),[card.id],"An open card stays open when Saucer's row replaces NEW")
        }
    }
    @MainActor func testQueuedGroupLeavesOutTastedBeersAndVisitors() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"a",name:"Alpha"),Beer(id:"b",name:"Bravo")]
            model.tastedBeers = [Beer(id:"a",name:"Alpha")]
            upstream.queue = [("2","Alpha","Nov 28, 2026 @ 05:00:00pm"),("1","Bravo","Nov 28, 2026 @ 04:40:00pm")]
            await model.refreshQueue()
            XCTAssertEqual(model.queuedFinderBeers.map(\.beer.id),["b"])
            model.session = MemberSession(memberId:"visitor",storeId:"1",storeName:"Fixture",sessionId:"visitor")
            XCTAssertEqual(model.queuedFinderBeers,[])
        }
    }

    @MainActor func testBeerLeftInTheQueueOvernightIsReportedEvenAfterSaucerDropsIt() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Example Oktoberfest (Draft)","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,25,22) }
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits,[],"Not missed while the visit may still be open")
            upstream.queue = []
            model.now = { self.at(10,26,20) }
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.name),["Example Oktoberfest (Draft)"])
        }
    }
    @MainActor func testQueuedBeerMatchesACleanTaplistNameWhenSaucerEscapedItsQueueName() async throws {
        try await withModel { model,_,upstream in
            model.allBeers = [Beer(id:"21905936",name:"New Holland Dragon's Milk Reserve - Triple Mash Stout (BTL)")]
            upstream.queue = [("9",#"New Holland Dragon\'s Milk Reserve - Triple Mash Stout (BTL)"#,"Nov 06, 2026 @ 03:50:47pm")]
            model.now = { self.at(11,6,16) }
            await model.refreshQueue()
            XCTAssertEqual(model.queuedBeerIDs,["21905936"])
            XCTAssertEqual(model.queue.map(\.name),["New Holland Dragon's Milk Reserve - Triple Mash Stout (BTL)"])
        }
    }
    @MainActor func testBeerLoggedWithAnEscapedNameBeforeTheUpdateIsCreditedByItsCleanTasting() async throws {
        try await withModel { model,db,upstream in
            let account = try XCTUnwrap(model.recommendationAccount)
            try db.recordQueue([QueueEntry(id:"9",name:#"Brasserie D\'achouffe La Chouffe (BTL)"#,date:"Nov 05, 2026 @ 08:10:00pm")],account:account,seenAt:self.at(11,5,20))
            model.now = { self.at(11,6,16) }
            upstream.tasted = ["Brasserie D'achouffe La Chouffe (BTL)"]
            await model.refresh()
            XCTAssertEqual(model.missedCredits,[])
        }
    }
    @MainActor func testBeerCreditedLaterLeavesTheReport() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Example Oktoberfest (Draft)","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits.count,1)
            upstream.tasted = ["Example Oktoberfest"]
            await model.refresh()
            XCTAssertEqual(model.missedCredits,[])
        }
    }
    @MainActor func testCreditedBeerStaysCreditedAfterTheRoundResets() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Example Oktoberfest (Draft)","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            upstream.queue = []; upstream.tasted = ["Example Oktoberfest"]
            await model.refresh()
            upstream.tasted = []
            await model.refresh()
            XCTAssertEqual(model.missedCredits,[],"A new round empties Tasted Brews but the beer was already credited")
        }
    }
    @MainActor func testOnlyFreshTastingsRecordCreditForGood() async throws {
        try await withModel { model,_,upstream in
            upstream.tasted = ["Repeat Favorite"]
            await model.refresh()
            upstream.tasted = []; upstream.queue = [("8","Repeat Favorite","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            await model.refresh()
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["8"],"Last round's cached tasting never credits this round's beer")
        }
    }
    @MainActor func testQueueScreenRefreshNoticesARoundResetHidingAMissedBeer() async throws {
        try await withModel { model,_,upstream in
            upstream.tasted = ["Repeat Favorite"]
            await model.refresh()
            upstream.tasted = []; upstream.queue = [("8","Repeat Favorite","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueueAndCredits()
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["8"])
        }
    }
    @MainActor func testRefreshingTheQueueScreenPicksUpCreditsThatArrivedMeanwhile() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Example Oktoberfest (Draft)","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueueAndCredits()
            XCTAssertEqual(model.missedCredits.count,1)
            upstream.queue = []; upstream.tasted = ["Example Oktoberfest"]
            await model.refreshQueueAndCredits()
            XCTAssertEqual(model.missedCredits,[])
        }
    }
    @MainActor func testBeerDeletedFromTheQueueBeforeItWasMissedIsNotReported() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Changed My Mind","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,25,21) }
            await model.refreshQueue()
            await model.deleteQueueEntry(model.queue[0])
            XCTAssertEqual(upstream.deleted,["7"])
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits,[])
        }
    }
    @MainActor func testStaleBeerDeletedFromTheQueueStaysReportedUntilTheMemberClearsIt() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Never Poured","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["7"])
            await model.deleteQueueEntry(model.queue[0])
            XCTAssertEqual(upstream.deleted,["7"])
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["7"],"Deleting the queue row does not erase the check-in record")
            model.dismissMissedCredit(try XCTUnwrap(model.missedCredits.first?.beers.first))
            XCTAssertEqual(model.missedCredits,[])
        }
    }
    @MainActor func testBeerThatBecameMissedSinceTheLastRefreshStaysReportedWhenDeleted() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Never Poured","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,25,22) }
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits,[])
            model.now = { self.at(10,26,9) }
            await model.deleteQueueEntry(model.queue[0])
            XCTAssertEqual(upstream.deleted,["7"])
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["7"],"Grace elapsed before the delete, so the beer is already missed")
        }
    }
    @MainActor func testBeerDeletedWhileTheLogCannotBeReadStaysReported() async throws {
        try await withModel { model,db,upstream in
            upstream.queue = [("7","Never Poured","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            let firstSeen = try XCTUnwrap(db.rows("SELECT first_seen FROM credit_log WHERE id='7'").first?["first_seen"])
            try db.execute("ALTER TABLE credit_log DROP COLUMN first_seen")
            await model.deleteQueueEntry(model.queue[0])
            XCTAssertEqual(upstream.deleted,["7"])
            try db.execute("ALTER TABLE credit_log ADD COLUMN first_seen REAL NOT NULL DEFAULT \(firstSeen)")
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["7"],"An unreadable log is no evidence the beer was a change of mind")
        }
    }
    @MainActor func testMemberCanRemoveABeerFromTheReport() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Got It Sorted","Oct 25, 2026 @ 09:21:29pm"),("8","Still Missing","Oct 25, 2026 @ 09:25:00pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            model.dismissMissedCredit(try XCTUnwrap(model.missedCredits.first?.beers.first))
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["8"])
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["8"])
        }
    }
    @MainActor func testMemberCanResolveAWholeVisitAndKeepOtherVisits() async throws {
        try await withModel { model,_,upstream in
            upstream.queue = [("7","Friday One","Oct 23, 2026 @ 08:00:00pm"),("8","Saturday One","Oct 25, 2026 @ 09:21:29pm"),
                              ("9","Saturday Two","Oct 25, 2026 @ 09:25:00pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            model.resolveMissedCreditVisit(try XCTUnwrap(model.missedCredits.first))
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["7"])
            await model.refreshQueue()
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["7"])
        }
    }
    @MainActor func testLogoutForgetsTheReport() async throws {
        try await withModel { model,db,upstream in
            upstream.queue = [("7","Private","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            await model.logout()
            XCTAssertEqual(model.missedCredits,[])
            XCTAssertEqual(try db.rows("SELECT COUNT(*) AS count FROM credit_log").first?["count"],"0")
        }
    }
    @MainActor func testSigningInAsSomeoneElseForgetsTheReport() async throws {
        try await withModel { model,db,upstream in
            upstream.queue = [("7","Private","Oct 25, 2026 @ 09:21:29pm")]
            model.now = { self.at(10,26,9) }
            await model.refreshQueue()
            upstream.queue = []
            let url = model.api.configuration.endpoint("member-dash.php")
            let cookies = ["member_id":"2","store__id":"2","PHPSESSID":"new"].map { HTTPCookie(properties:[.domain:url.host!, .path:"/", .name:$0.key, .value:$0.value])! }
            var reportDuringSwitch: [MissedCreditVisit]?
            model.activityCleanup = { if model.session?.memberId == "2" { reportDuringSwitch = model.missedCredits } }
            try await model.completeLogin(url:url,nativeCookies:cookies)
            XCTAssertEqual(reportDuringSwitch,[],"The new member is never shown the previous member's beers")
            XCTAssertEqual(model.missedCredits,[])
            XCTAssertEqual(try db.rows("SELECT COUNT(*) AS count FROM credit_log").first?["count"],"0")
        }
    }
    @MainActor func testPreviousMembersTastingsNeverCreditTheNextMembersBeers() async throws {
        try await withModel { model,_,upstream in
            upstream.tasted = ["Shared Favorite"]
            await model.refresh()
            let url = model.api.configuration.endpoint("member-dash.php")
            let cookies = ["member_id":"2","store__id":"2","PHPSESSID":"new"].map { HTTPCookie(properties:[.domain:url.host!, .path:"/", .name:$0.key, .value:$0.value])! }
            model.now = { self.at(10,26,9) }
            model.activityCleanup = {
                guard model.session?.memberId == "2" else { return }
                upstream.tasted = []; upstream.queue = [("9","Shared Favorite","Oct 25, 2026 @ 09:21:29pm")]
                await model.refreshQueue()
            }
            try await model.completeLogin(url:url,nativeCookies:cookies)
            XCTAssertEqual(model.missedCredits.flatMap(\.beers).map(\.id),["9"],"The new member never tasted it")
        }
    }
}
