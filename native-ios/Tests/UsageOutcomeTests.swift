import XCTest
@testable import BeerSelectorNative

/// Check-in outcome events: what the dispatcher counts for an operation saved with the
/// `outcomeTracked` marker, and that an operation without it counts nothing new.
final class UsageOutcomeTests: XCTestCase {
    private struct Context {
        let model: AppModel
        let db: BeerDatabase
        let fixture: HTTPFixture
        let usage: UsageSpy
    }

    @MainActor private func withModel(baseURL: URL? = nil, _ body: @MainActor (Context) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let key = "usage_outcome_" + UUID().uuidString
        let credentials = CredentialStore(prefix:key,sessionStorageKey:key + "_session")
        let fixture = HTTPFixture()
        var configuration = APIConfiguration()
        configuration.enrichmentURL = nil
        configuration.enrichmentKey = nil
        if let baseURL { configuration.baseURL = baseURL }
        let model = AppModel(api:fixture.api(configuration:configuration),credentials:credentials,monitorConnectivity:false)
        let db = try BeerDatabase(url:folder.appendingPathComponent("beers.db"))
        model.db = db
        model.activityUpdate = { _,_ in }; model.webCookieCleanup = {}
        model.operationBackoff = { _ in }
        model.session = MemberSession(memberId:"1",storeId:"1",storeName:"Fixture",sessionId:"session")
        let usage = UsageSpy()
        model.usage = usage
        defer { fixture.handler = nil; try? credentials.clear(); try? FileManager.default.removeItem(at:folder) }
        try await body(Context(model:model,db:db,fixture:fixture,usage:usage))
    }

    @discardableResult @MainActor private func seed(_ c: Context, marked: Bool = true, recommendation: Bool = false, extra: [String:String] = [:]) throws -> String {
        var payload = ["beerId":"b","beerName":"Beer","memberId":"1","storeId":"1","storeName":"Fixture"].merging(extra) { $1 }
        if marked { payload["outcomeTracked"] = "true" }
        if recommendation { payload["recommendation"] = "true" }
        let id = try c.db.enqueue(type:"CHECK_IN_BEER",payload:payload)
        try c.model.reload()
        return id
    }

    private static func fields(_ request: URLRequest) -> [String:String] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating:0,count:4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer,maxLength:buffer.count)
                if count <= 0 { break }
                data.append(contentsOf:buffer.prefix(count))
            }
        }
        var components = URLComponents()
        components.percentEncodedQuery = String(decoding:data,as:UTF8.self)
        return Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
    }

    /// Answers addToQueue.php with `checkIn` and every other request with an empty queue.
    private static func responding(_ checkIn: @escaping (URLRequest) async throws -> (Int, Data)) -> HTTPFixture.Handler {
        { request in
            if request.url!.path == "/addToQueue.php" { return try await checkIn(request) }
            return (200,Data("<p>No beers currently in your queue.</p>".utf8))
        }
    }

    /// Runs the scenario on a fresh model with one seeded check-in and returns every event recorded.
    @MainActor private func events(marked: Bool, recommendation: Bool = false, retryCount: Int = 0, baseURL: URL? = nil,
                                   _ scenario: @MainActor (Context, String) async throws -> Void) async throws -> [UsageEvent] {
        var recorded: [UsageEvent] = []
        try await withModel(baseURL:baseURL) { c in
            let id = try seed(c,marked:marked,recommendation:recommendation)
            if retryCount > 0 { try c.db.execute("UPDATE operation_queue SET retry_count=? WHERE id=?",[String(retryCount),id]); try c.model.reload() }
            try await scenario(c,id)
            recorded = c.usage.events
        }
        return recorded
    }

    /// Runs the scenario with the marker and without it. Without it, no outcome event may be counted.
    @MainActor private func assertOutcomes(_ expected: [UsageEvent], recommendation: Bool = false, retryCount: Int = 0, baseURL: URL? = nil,
                                           file: StaticString = #filePath, line: UInt = #line,
                                           _ scenario: @MainActor (Context, String) async throws -> Void) async throws {
        let marked = try await events(marked:true,recommendation:recommendation,retryCount:retryCount,baseURL:baseURL,scenario)
        let unmarked = try await events(marked:false,recommendation:recommendation,retryCount:retryCount,baseURL:baseURL,scenario)
        XCTAssertEqual(marked,expected,"marked",file:file,line:line)
        XCTAssertEqual(unmarked,expected.filter { !Self.outcomeEvents.contains($0) },"unmarked",file:file,line:line)
    }

    private static let outcomeEvents: Set<UsageEvent> = [.checkinDelivered,.checkinAttemptFailed,.checkinNeedsReview]

    private static func rejecting(_ body: String) -> HTTPFixture.Handler { responding { _ in (200,Data(body.utf8)) } }
    private static var failing: HTTPFixture.Handler { responding { _ in throw URLError(.badServerResponse) } }

    // MARK: Delivered

    @MainActor func testADeliveredCheckInCountsOnceEvenWhenItsTrackedCountWasNeverRecorded() async throws {
        try await assertOutcomes([.checkinDelivered]) { c, _ in
            c.fixture.handler = Self.responding { _ in (200,Data()) }
            await c.model.processOperations()
            XCTAssertEqual(try c.db.operations().count,0)
        }
    }

    @MainActor func testARecommendationWithAnEmptyBodyIsDelivered() async throws {
        try await assertOutcomes([.checkinDelivered],recommendation:true) { c, id in
            c.fixture.handler = Self.responding { _ in (200,Data()) }
            await c.model.processOperations(only:id)
        }
    }

    @MainActor func testAReloadThatFailsAfterDeliveryCountsTheDeliveryOnly() async throws {
        try await assertOutcomes([.checkinDelivered]) { c, _ in
            let db = c.db
            c.fixture.handler = Self.responding { _ in try db.execute("ALTER TABLE rewards RENAME TO rewards_broken"); return (200,Data()) }
            await c.model.processOperations()
        }
    }

    // MARK: Failed attempts and review

    @MainActor func testAnUnconfirmedRecommendationIsAFailedAttemptThatEndsInReview() async throws {
        try await assertOutcomes([.checkinAttemptFailed,.checkinNeedsReview],recommendation:true) { c, id in
            c.fixture.handler = Self.rejecting(#"{"queued":true}"#)
            await c.model.processOperations(only:id)
        }
    }

    @MainActor func testARejectedCheckInIsAFailedAttemptThatStaysPending() async throws {
        try await assertOutcomes([.checkinAttemptFailed]) { c, _ in
            c.fixture.handler = Self.rejecting(#"{"success":false,"error":"no"}"#)
            await c.model.processOperations()
            XCTAssertEqual(try c.db.operations().map(\.status),["pending"])
        }
    }

    @MainActor func testAnAcceptedCheckInWhoseLocalDeleteFailsIsAFailedAttempt() async throws {
        try await assertOutcomes([.checkinAttemptFailed]) { c, _ in
            try c.db.execute("CREATE TRIGGER keep BEFORE DELETE ON operation_queue BEGIN SELECT RAISE(ABORT,'kept'); END")
            c.fixture.handler = Self.responding { _ in (200,Data()) }
            await c.model.processOperations()
            XCTAssertEqual(try c.db.operations().map(\.status),["pending"])
        }
    }

    @MainActor func testFourFailedDrainsThenTwoFailedRetriesThenASuccess() async throws {
        let attempt: [UsageEvent] = [.checkinAttemptFailed]
        let review: [UsageEvent] = [.checkinAttemptFailed,.checkinNeedsReview]
        let expected = attempt + attempt + attempt + review
            + [.operationRetried] + review + [.operationRetried] + review + [.operationRetried,.checkinDelivered]
        try await assertOutcomes(expected) { c, id in
            c.fixture.handler = Self.failing
            for _ in 0..<4 { await c.model.processOperations() }
            XCTAssertEqual(try c.db.operations().map(\.status),["failed"])
            for _ in 0..<2 { await c.model.retryOperation(id) }
            c.fixture.handler = Self.responding { _ in (200,Data()) }
            await c.model.retryOperation(id)
            XCTAssertEqual(try c.db.operations().count,0)
        }
    }

    @MainActor func testACancelledAttemptThatExhaustsRetriesEndsInReviewWithoutAFailedAttempt() async throws {
        try await assertOutcomes([.checkinNeedsReview],retryCount:3) { c, _ in
            c.fixture.handler = Self.responding { _ in throw URLError(.cancelled) }
            await c.model.processOperations()
            XCTAssertEqual(try c.db.operations().map(\.status),["failed"])
        }
    }

    @MainActor func testARequestThatThrowsBeforeAnyNetworkIOIsAFailedAttempt() async throws {
        let untrusted = URL(string:"https://someone@tapthatapp.beerknurd.com")!
        for (retryCount, expected) in [(0, [UsageEvent.checkinAttemptFailed]), (3, [.checkinAttemptFailed,.checkinNeedsReview])] {
            try await assertOutcomes(expected,retryCount:retryCount,baseURL:untrusted) { c, _ in
                var sent = 0
                c.fixture.handler = Self.responding { _ in sent += 1; return (200,Data()) }
                await c.model.processOperations()
                XCTAssertEqual(sent,0)
            }
        }
    }

    @MainActor func testAStatusUpdateThatFailsCountsTheAttemptButNoReview() async throws {
        for retryCount in [0, 3] {
            try await assertOutcomes([.checkinAttemptFailed],retryCount:retryCount) { c, _ in
                try c.db.execute("CREATE TRIGGER stuck BEFORE UPDATE OF status ON operation_queue WHEN OLD.status='retrying' BEGIN SELECT RAISE(ABORT,'stuck'); END")
                c.fixture.handler = Self.failing
                await c.model.processOperations()
                XCTAssertEqual(try c.db.operations().map(\.status),["retrying"])
            }
        }
    }

    // MARK: Not counted

    @MainActor func testAnEpochChangeAfterTheRequestOrInsideTheCatchCountsNothing() async throws {
        try await assertOutcomes([]) { c, _ in
            let model = c.model
            c.fixture.handler = Self.responding { _ in model.invalidatePreviewWork(); return (200,Data()) }
            await c.model.processOperations()
        }
        try await assertOutcomes([]) { c, _ in
            let model = c.model
            c.fixture.handler = Self.responding { _ in model.invalidatePreviewWork(); throw URLError(.badServerResponse) }
            await c.model.processOperations()
        }
    }

    @MainActor func testACancellationDuringBackoffAddsNothingToTheAttemptsOwnEvents() async throws {
        try await assertOutcomes([.checkinAttemptFailed],retryCount:1) { c, _ in
            try seed(c,marked:true)
            c.model.operationBackoff = { _ in throw CancellationError() }
            c.fixture.handler = Self.failing
            await c.model.processOperations()
        }
    }

    @MainActor func testAPreDispatchStatusWriteOrReloadThatFailsCountsNothing() async throws {
        try await assertOutcomes([]) { c, _ in
            try c.db.execute("CREATE TRIGGER refuse BEFORE UPDATE OF status ON operation_queue WHEN NEW.status='retrying' BEGIN SELECT RAISE(ABORT,'refused'); END")
            c.fixture.handler = Self.failing
            await c.model.processOperations()
        }
        try await assertOutcomes([]) { c, _ in
            try c.db.execute("ALTER TABLE rewards RENAME TO rewards_broken")
            var sent = 0
            c.fixture.handler = Self.responding { _ in sent += 1; return (200,Data()) }
            await c.model.processOperations()
            XCTAssertEqual(sent,0)
        }
    }

    @MainActor func testARecommendationWhosePreDispatchReloadFailsCountsNothing() async throws {
        try await assertOutcomes([],recommendation:true) { c, id in
            try c.db.execute("ALTER TABLE rewards RENAME TO rewards_broken")
            var sent = 0
            c.fixture.handler = Self.responding { request in if request.url!.path == "/addToQueue.php" { sent += 1 }; return (200,Data()) }
            await c.model.processOperations(only:id)
            XCTAssertEqual(sent,0)
        }
    }

    @MainActor func testPreviewModeCountsNothing() async throws {
        try await assertOutcomes([]) { c, _ in
            c.model.session = MemberSession(memberId:"preview",storeId:"1",storeName:"Fixture",sessionId:"session")
            c.fixture.handler = Self.responding { _ in (200,Data()) }
            await c.model.processOperations()
        }
    }

    @MainActor func testAMalformedOperationOrOneForAnotherMemberOrStoreCountsNothing() async throws {
        try await withModel { c in
            try c.db.enqueue(type:"CHECK_IN_BEER",payload:["beerId":"a","memberId":"1","storeId":"1","outcomeTracked":"true"])
            try c.db.enqueue(type:"CHECK_IN_BEER",payload:["beerId":"b","beerName":"B","memberId":"2","storeId":"1","storeName":"F","outcomeTracked":"true"])
            try c.db.enqueue(type:"CHECK_IN_BEER",payload:["beerId":"c","beerName":"C","memberId":"1","storeId":"2","storeName":"F","outcomeTracked":"true"])
            try c.model.reload()
            c.fixture.handler = Self.responding { _ in (200,Data()) }
            await c.model.processOperations()
            XCTAssertEqual(try c.db.operations().count,3)
            XCTAssertEqual(c.usage.events,[])
        }
    }

    // MARK: Backoff

    @MainActor func testAFailedDrainOfARetriedOperationBacksOffForTheCappedDuration() async throws {
        try await withModel { c in
            let twice = try seed(c)
            try c.db.execute("UPDATE operation_queue SET retry_count=2 WHERE id=?",[twice])
            var waits: [Duration] = []
            c.model.operationBackoff = { waits.append($0) }
            c.fixture.handler = Self.responding { _ in throw URLError(.badServerResponse) }
            await c.model.processOperations()
            try c.db.execute("UPDATE operation_queue SET status='pending',retry_count=6 WHERE id=?",[twice])
            try c.model.reload()
            await c.model.processOperations()
            XCTAssertEqual(waits,[.seconds(4),.seconds(30)])
        }
    }

    // MARK: The request

    @MainActor func testOnlyTheFourNamedFieldsReachFlyingSaucer() async throws {
        try await withModel { c in
            try seed(c,extra:["unknownKey":"secret"])
            var sent: [[String:String]] = []
            c.fixture.handler = Self.responding { request in sent.append(Self.fields(request)); return (200,Data()) }
            await c.model.processOperations()
            XCTAssertEqual(sent.map { Set($0.keys) },[["chitCode","chitBrewId","chitBrewName","chitStoreName"]])
        }
    }
}
