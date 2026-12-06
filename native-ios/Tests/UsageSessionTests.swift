import XCTest
@testable import BeerSelectorNative

/// The worker plan's session rule: a new session after 3+ hours away from the foreground,
/// across cold launches, decided once per return to the foreground.
final class UsageSessionTests: XCTestCase {
    private static let dimensions = UsageDimensions(appVersion:"1.1.0",aiStatus:.appleIntelligence,osMajor:26)
    private static let hour: TimeInterval = 3600

    private struct Device {
        let url: URL
        let clock = UsageTestClock()
        let ids = UsageTestIDs()
        func launch() -> UsageRecorder { UsageRecorder(url:url,now:{ clock.now },newID:{ ids.make() }) }
    }

    private func device() -> Device {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("UsageSessionTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        return Device(url:directory.appendingPathComponent("state.json"))
    }

    private func sessions(_ device: Device) async -> Int {
        let recorder = device.launch()
        var total = 0
        while let batch = await recorder.nextBatch() {
            let object = (try? JSONSerialization.jsonObject(with:batch.body)) as? [String:Any]
            let events = object?["events"] as? [[String:Any]] ?? []
            total += events.first { $0["name"] as? String == "session_started" }?["count"] as? Int ?? 0
            await recorder.acknowledge(batch.batchID)
        }
        return total
    }

    private func counts(_ device: Device) async -> [[String:Int]] {
        let recorder = device.launch()
        var batches: [[String:Int]] = []
        while let batch = await recorder.nextBatch() {
            let object = (try? JSONSerialization.jsonObject(with:batch.body)) as? [String:Any]
            let events = object?["events"] as? [[String:Any]] ?? []
            batches.append(Dictionary(uniqueKeysWithValues:events.compactMap { item in
                (item["name"] as? String).flatMap { name in (item["count"] as? Int).map { (name, $0) } }
            }))
            await recorder.acknowledge(batch.batchID)
        }
        return batches
    }

    private func returnToForeground(_ recorder: UsageRecorder) async {
        await recorder.phaseChanged(.inactive,dimensions:Self.dimensions)
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
    }

    private func leave(_ recorder: UsageRecorder) async {
        await recorder.phaseChanged(.inactive,dimensions:Self.dimensions)
        await recorder.phaseChanged(.background,dimensions:Self.dimensions)
    }

    func testTheFirstLaunchEverStartsOneSession() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        let started = await sessions(device)
        XCTAssertEqual(started,1)
    }

    func testLaunchingAndBecomingActiveDecidesOnceAndInterruptionsStartNothing() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.inactive,dimensions:Self.dimensions)
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        for _ in 0..<3 {
            device.clock.advance(4 * Self.hour)
            await returnToForeground(recorder)
        }
        let started = await sessions(device)
        XCTAssertEqual(started,1)
    }

    func testAWarmReturnWithinThreeHoursContinuesTheSession() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(recorder)
        device.clock.advance(3 * Self.hour - 1)
        await returnToForeground(recorder)
        let started = await sessions(device)
        XCTAssertEqual(started,1)
    }

    func testAWarmReturnAfterThreeHoursStartsOneNewSession() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(recorder)
        device.clock.advance(3 * Self.hour)
        await returnToForeground(recorder)
        await returnToForeground(recorder)
        let started = await sessions(device)
        XCTAssertEqual(started,2)
    }

    func testAColdReturnIsMeasuredFromTheLastForegroundMoment() async {
        let device = device()
        let first = device.launch()
        await first.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(first)

        device.clock.advance(1 * Self.hour)
        let killedDuringTrivia = device.launch()
        await killedDuringTrivia.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(killedDuringTrivia)

        device.clock.advance(3 * Self.hour)
        let nextDay = device.launch()
        await nextDay.phaseChanged(.active,dimensions:Self.dimensions)

        let started = await sessions(device)
        XCTAssertEqual(started,2)
    }

    func testAnEventRecordedAtTheMomentOfReturnDoesNotHideAThreeHourGap() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(recorder)
        device.clock.advance(3 * Self.hour)
        await recorder.record(.viewHome,dimensions:Self.dimensions,whileActive:true)
        await returnToForeground(recorder)
        let started = await sessions(device)
        XCTAssertEqual(started,2)
    }

    func testWorkFinishingAfterBackgroundingDoesNotExtendTheSession() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(recorder)
        device.clock.advance(20)
        await recorder.record(.rewardQueued,dimensions:Self.dimensions,whileActive:false)
        device.clock.advance(3 * Self.hour - 20)
        await returnToForeground(recorder)
        let started = await sessions(device)
        XCTAssertEqual(started,2)
    }

    func testACrashWhileActiveIsMeasuredFromTheLastRefresh() async {
        let within = device()
        let crashed = within.launch()
        await crashed.phaseChanged(.active,dimensions:Self.dimensions)
        within.clock.advance(50 * 60)
        await crashed.refreshActivity()
        within.clock.advance(3 * Self.hour - 1)
        await within.launch().phaseChanged(.active,dimensions:Self.dimensions)
        let sameSession = await sessions(within)

        let after = device()
        let crashedAgain = after.launch()
        await crashedAgain.phaseChanged(.active,dimensions:Self.dimensions)
        await crashedAgain.record(.viewHome,dimensions:Self.dimensions,whileActive:true)
        after.clock.advance(3 * Self.hour)
        await after.launch().phaseChanged(.active,dimensions:Self.dimensions)
        let newSession = await sessions(after)

        XCTAssertEqual(sameSession,1)
        XCTAssertEqual(newSession,2)
    }

    func testTheRefreshDoesNothingWhileTheDecisionIsPending() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(recorder)
        device.clock.advance(3 * Self.hour)
        await recorder.refreshActivity()
        await returnToForeground(recorder)
        let started = await sessions(device)
        XCTAssertEqual(started,2)
    }

    func testASessionWhoseWriteFailedIsSavedByTheNextWrite() async throws {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(recorder)
        device.clock.advance(3 * Self.hour)
        let directory = device.url.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions:0o555],ofItemAtPath:directory)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:directory) }

        await returnToForeground(recorder)
        try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:directory)
        device.clock.advance(60)
        await recorder.refreshActivity()

        let started = await sessions(device)
        XCTAssertEqual(started,2)
    }

    func testEverySessionStartIsCountedAsTrackedInTheSameBatch() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(recorder)
        device.clock.advance(3 * Self.hour)
        await returnToForeground(recorder)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":2,"session_tracked":2]])
    }

    private func startSession(_ device: Device, _ recorder: UsageRecorder) async {
        await leave(recorder)
        device.clock.advance(3 * Self.hour)
        await returnToForeground(recorder)
    }

    func testASessionStartIsOneWriteHoldingBothCountsAndNoFlags() async throws {
        let device = device()
        let writer = UsageTestWriter()
        let recorder = UsageRecorder(url:device.url,now:{ device.clock.now },newID:{ device.ids.make() },write:writer.write)
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        XCTAssertEqual(writer.writes.count,1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:try XCTUnwrap(writer.writes.first)) as? [String:Any])
        let live = try XCTUnwrap(object["live"] as? [[String:Any]])
        XCTAssertEqual(live.map { $0["counts"] as? [String:Int] },[["session_started":1,"session_tracked":1]])
        XCTAssertEqual(object["trackedFlags"] as? [String],[])
    }

    func testTheFirstCheckInOfASessionFlagsItOnce() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":1,"session_tracked":1,"checkin_queued":2,"session_with_checkin":1]])
    }

    func testACheckInInEachOfTwoSessionsFlagsBoth() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await startSession(device,recorder)
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":2,"session_tracked":2,"checkin_queued":2,"session_with_checkin":2]])
    }

    func testOpeningSuggestionsFlagsTheSessionOnceAndAgainInTheNext() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await recorder.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        await recorder.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        await startSession(device,recorder)
        await recorder.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":2,"session_tracked":2,"suggestions_opened":3,"session_with_suggestions":2]])
    }

    func testTheFlagIsCountedUnderTheTriggersDimensions() async {
        let device = device()
        let recorder = device.launch()
        let upgraded = UsageDimensions(appVersion:"1.2.0",aiStatus:.notEnabled,osMajor:26)
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        device.clock.advance(1)
        await recorder.record(.checkinQueued,dimensions:upgraded,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":1,"session_tracked":1],["checkin_queued":1,"session_with_checkin":1]])
    }

    func testOtherEventsSetNoFlag() async {
        let device = device()
        let recorder = device.launch()
        let flags: Set<UsageEvent> = [.sessionWithCheckin,.sessionWithSuggestions]
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        for event in UsageEvent.allCases where ![.checkinQueued,.suggestionsOpened].contains(event) && !flags.contains(event) {
            await recorder.record(event,dimensions:Self.dimensions,whileActive:true)
        }
        let sent = await counts(device)
        XCTAssertEqual(sent.flatMap(\.keys).filter { flags.map(\.rawValue).contains($0) },[])
        XCTAssertFalse(sent.isEmpty)
    }

    func testAFlagSurvivesARelaunchInsideTheSession() async {
        let device = device()
        let first = device.launch()
        await first.phaseChanged(.active,dimensions:Self.dimensions)
        await first.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await leave(first)
        device.clock.advance(Self.hour)
        let relaunched = device.launch()
        await relaunched.phaseChanged(.active,dimensions:Self.dimensions)
        await relaunched.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await relaunched.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":1,"session_tracked":1,"checkin_queued":2,"session_with_checkin":1,
                              "suggestions_opened":1,"session_with_suggestions":1]])
    }

    func testATrackedSessionStillEarnsItsFlagAfterARelaunch() async {
        let device = device()
        let first = device.launch()
        await first.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(first)
        device.clock.advance(Self.hour)
        let relaunched = device.launch()
        await relaunched.phaseChanged(.active,dimensions:Self.dimensions)
        await relaunched.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":1,"session_tracked":1,"checkin_queued":1,"session_with_checkin":1]])
    }

    func testAFlagSurvivesRefreshFreezeAcknowledgeAndRelaunch() async throws {
        let device = device()
        let first = device.launch()
        await first.phaseChanged(.active,dimensions:Self.dimensions)
        await first.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        device.clock.advance(60)
        await first.refreshActivity()
        let frozenValue = await first.nextBatch()
        let frozen = try XCTUnwrap(frozenValue)
        await first.acknowledge(frozen.batchID)
        await leave(first)
        device.clock.advance(60)
        let relaunched = device.launch()
        await relaunched.phaseChanged(.active,dimensions:Self.dimensions)
        await relaunched.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        await relaunched.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await relaunched.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["suggestions_opened":2,"checkin_queued":1,"session_with_checkin":1]])
    }

    func testAPendingBatchExpiringDuringALiveSessionKeepsTheFlags() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        _ = await recorder.nextBatch()
        device.clock.advance(UsageState.pendingLifetime + 1)
        let afterExpiry = await recorder.nextBatch()
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await recorder.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertNil(afterExpiry)
        XCTAssertEqual(sent,[["checkin_queued":1,"suggestions_opened":1,"session_with_suggestions":1]])
    }

    func testASessionStartedAfterARelaunchResetsTheFlags() async {
        let device = device()
        let first = device.launch()
        await first.phaseChanged(.active,dimensions:Self.dimensions)
        await first.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await leave(first)
        device.clock.advance(3 * Self.hour)
        let relaunched = device.launch()
        await relaunched.phaseChanged(.active,dimensions:Self.dimensions)
        await relaunched.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":2,"session_tracked":2,"checkin_queued":2,"session_with_checkin":2]])
    }

    private func removeTrackedFlags(_ device: Device) throws {
        let data = try Data(contentsOf:device.url)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertNotNil(object.removeValue(forKey:"trackedFlags"))
        try JSONSerialization.data(withJSONObject:object).write(to:device.url,options:.atomic)
    }

    func testASnapshotWithoutFlagsIsUntrackedUntilTheNextSessionStart() async throws {
        let device = device()
        let first = device.launch()
        await first.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(first)
        try removeTrackedFlags(device)
        device.clock.advance(Self.hour)
        let legacy = device.launch()
        await legacy.phaseChanged(.active,dimensions:Self.dimensions)
        await legacy.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await legacy.record(.suggestionsOpened,dimensions:Self.dimensions,whileActive:true)
        await startSession(device,legacy)
        await legacy.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":2,"session_tracked":2,"checkin_queued":2,"suggestions_opened":1,"session_with_checkin":1]])
    }

    func testATriggerBeforeTheFirstActivationEverFlagsNothing() async {
        let device = device()
        let recorder = device.launch()
        await recorder.record(.checkinQueued,dimensions:Self.dimensions)
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["checkin_queued":1,"session_started":1,"session_tracked":1]])
    }

    private struct PendingCase {
        let gap: TimeInterval
        let flaggedBefore: Bool
        let starts: Bool
        let expected: [String:Int]
    }

    func testATriggerWhileTheDecisionIsPendingCountsAgainstTheStoredSessionAndLeavesTheDecisionAlone() async {
        let cases = [
            PendingCase(gap:3 * Self.hour - 1,flaggedBefore:false,starts:false,
                        expected:["session_started":1,"session_tracked":1,"checkin_queued":2,"session_with_checkin":1]),
            PendingCase(gap:3 * Self.hour - 1,flaggedBefore:true,starts:false,
                        expected:["session_started":1,"session_tracked":1,"checkin_queued":3,"session_with_checkin":1]),
            PendingCase(gap:3 * Self.hour,flaggedBefore:false,starts:true,
                        expected:["session_started":2,"session_tracked":2,"checkin_queued":2,"session_with_checkin":2]),
            PendingCase(gap:3 * Self.hour,flaggedBefore:true,starts:true,
                        expected:["session_started":2,"session_tracked":2,"checkin_queued":3,"session_with_checkin":2]),
        ]
        for item in cases {
            let device = device()
            let recorder = device.launch()
            await recorder.phaseChanged(.active,dimensions:Self.dimensions)
            if item.flaggedBefore { await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true) }
            await leave(recorder)
            device.clock.advance(item.gap)
            await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
            await recorder.phaseChanged(.inactive,dimensions:Self.dimensions)
            let started = await recorder.phaseChanged(.active,dimensions:Self.dimensions)
            await recorder.record(.checkinQueued,dimensions:Self.dimensions)
            device.clock.advance(3 * Self.hour - 1)
            await device.launch().phaseChanged(.active,dimensions:Self.dimensions)
            let sent = await counts(device)
            XCTAssertEqual(started,item.starts,"gap \(item.gap), flagged \(item.flaggedBefore)")
            XCTAssertEqual(sent,[item.expected],"gap \(item.gap), flagged \(item.flaggedBefore)")
        }
    }

    func testAnEarlyCheckInOnAFlaggedSessionLeavesTheNextSessionUnflagged() async {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await leave(recorder)
        device.clock.advance(3 * Self.hour)
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await returnToForeground(recorder)
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":2,"session_tracked":2,"checkin_queued":2,"session_with_checkin":1]])
    }

    private func makeReadOnly(_ device: Device) throws -> () throws -> Void {
        let directory = device.url.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions:0o555],ofItemAtPath:directory)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:directory) }
        return { try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:directory) }
    }

    func testATriggerWhoseWriteFailedIsSavedWithItsFlagByTheNextWrite() async throws {
        let device = device()
        let recorder = device.launch()
        await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        let restore = try makeReadOnly(device)
        await recorder.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        try restore()
        device.clock.advance(60)
        await recorder.refreshActivity()
        let sent = await counts(device)
        XCTAssertEqual(sent,[["session_started":1,"session_tracked":1,"checkin_queued":1,"session_with_checkin":1]])
    }

    func testATriggerWhoseWriteFailedBeforeARelaunchIsLostWithItsFlag() async throws {
        let device = device()
        let first = device.launch()
        await first.phaseChanged(.active,dimensions:Self.dimensions)
        let restore = try makeReadOnly(device)
        await first.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        try restore()
        let lost = await counts(device)
        let relaunched = device.launch()
        await relaunched.phaseChanged(.active,dimensions:Self.dimensions)
        await relaunched.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        let after = await counts(device)
        XCTAssertEqual(lost,[["session_started":1,"session_tracked":1]])
        XCTAssertEqual(after,[["checkin_queued":1,"session_with_checkin":1]])
    }

    func testANewOldNewRoundTripLeavesTheSessionUntrackedUntilTheNextStart() async throws {
        let device = device()
        let first = device.launch()
        await first.phaseChanged(.active,dimensions:Self.dimensions)
        await first.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await leave(first)
        let installID = try UsageOlderBuild.installID(device.url)
        try UsageOlderBuild.rewrite(device.url)
        device.clock.advance(Self.hour)
        let upgraded = device.launch()
        let continued = await upgraded.phaseChanged(.active,dimensions:Self.dimensions)
        await upgraded.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        await startSession(device,upgraded)
        await upgraded.record(.checkinQueued,dimensions:Self.dimensions,whileActive:true)
        let sent = await counts(device)
        XCTAssertFalse(continued,"lastActiveAt survived the older build")
        XCTAssertEqual(try UsageOlderBuild.installID(device.url),installID)
        XCTAssertEqual(sent,[["session_started":2,"session_tracked":1,"checkin_queued":3,"session_with_checkin":1]])
    }

    func testBecomingActiveReportsWhetherASessionStarted() async {
        let device = device()
        let recorder = device.launch()
        let first = await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        await leave(recorder)
        device.clock.advance(60)
        await recorder.phaseChanged(.inactive,dimensions:Self.dimensions)
        let quickReturn = await recorder.phaseChanged(.active,dimensions:Self.dimensions)
        XCTAssertTrue(first)
        XCTAssertFalse(quickReturn)
    }
}

private actor CountingTransport: UsageTransport {
    private(set) var bodies: [Data] = []
    func send(_ body: Data) async -> UsageSendOutcome { bodies.append(body); return .accepted }
}

@MainActor
final class UsageTelemetryTests: XCTestCase {
    private static let hour: TimeInterval = 3600

    private func telemetry(transport: (any UsageTransport)?, clock: UsageTestClock? = nil) -> UsageTelemetry {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("UsageTelemetryTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        return UsageTelemetry(
            recorder:UsageRecorder(url:directory.appendingPathComponent("state.json"),now:{ clock?.now ?? Date() }),
            transport:transport,
            dimensions:{ UsageDimensions(appVersion:"1.1.0",aiStatus:.appleIntelligence,osMajor:26) },
            backgroundTask:{ work in await work() }
        )
    }

    private func names(_ bodies: [Data]) -> [[String]] {
        bodies.map { body in
            let object = (try? JSONSerialization.jsonObject(with:body)) as? [String:Any]
            return (object?["events"] as? [[String:Any]] ?? []).compactMap { $0["name"] as? String }
        }
    }

    func testStartingASessionFlushes() async {
        let transport = CountingTransport()
        let telemetry = telemetry(transport:transport)

        telemetry.scenePhase(.active)
        await telemetry.idle()

        let sent = await transport.bodies
        XCTAssertEqual(names(sent),[["session_started","session_tracked"]])
    }

    func testMovingToTheBackgroundFlushesEventsRecordedInOrder() async {
        let transport = CountingTransport()
        let telemetry = telemetry(transport:transport)
        telemetry.scenePhase(.active)
        await telemetry.idle()

        telemetry.record(.viewHome)
        telemetry.record(.viewQueue)
        telemetry.scenePhase(.inactive)
        telemetry.scenePhase(.background)
        await telemetry.idle()

        let sent = await transport.bodies
        XCTAssertEqual(names(sent),[["session_started","session_tracked"],["view_home","view_queue"]])
    }

    private func drained(_ telemetry: UsageTelemetry) async -> [String:Int] {
        await telemetry.idle()
        var total: [String:Int] = [:]
        while let batch = await telemetry.recorder.nextBatch() {
            let object = (try? JSONSerialization.jsonObject(with:batch.body)) as? [String:Any]
            for item in object?["events"] as? [[String:Any]] ?? [] {
                if let name = item["name"] as? String, let count = item["count"] as? Int { total[name, default:0] += count }
            }
            await telemetry.recorder.acknowledge(batch.batchID)
        }
        return total
    }

    private func leave(_ telemetry: UsageTelemetry) async {
        telemetry.scenePhase(.inactive)
        telemetry.scenePhase(.background)
        await telemetry.idle()
    }

    func testATriggerJustUnderTheGapThenAnActivationJustOverItStartsANewSession() async {
        let clock = UsageTestClock()
        let telemetry = telemetry(transport:nil,clock:clock)
        telemetry.scenePhase(.active)
        await leave(telemetry)
        clock.advance(3 * Self.hour - 1)
        telemetry.record(.checkinQueued)
        await telemetry.idle()
        clock.advance(2)
        telemetry.scenePhase(.active)
        let sent = await drained(telemetry)
        XCTAssertEqual(sent,["session_started":2,"session_tracked":2,"checkin_queued":1,"session_with_checkin":1])
    }

    func testATriggerWithNoActivationAfterwardsStartsNoSession() async {
        let clock = UsageTestClock()
        let telemetry = telemetry(transport:nil,clock:clock)
        telemetry.scenePhase(.active)
        await leave(telemetry)
        clock.advance(4 * Self.hour)
        telemetry.record(.checkinQueued)
        let sent = await drained(telemetry)
        XCTAssertEqual(sent,["session_started":1,"session_tracked":1,"checkin_queued":1,"session_with_checkin":1])
    }

    func testABackgroundBetweenTriggerAndActivationStillLetsTheActivationDecide() async {
        let clock = UsageTestClock()
        let telemetry = telemetry(transport:nil,clock:clock)
        telemetry.scenePhase(.active)
        await leave(telemetry)
        clock.advance(4 * Self.hour)
        telemetry.record(.suggestionsOpened)
        await leave(telemetry)
        clock.advance(60)
        telemetry.scenePhase(.active)
        await telemetry.idle()
        telemetry.record(.suggestionsOpened)
        let sent = await drained(telemetry)
        XCTAssertEqual(sent,["session_started":2,"session_tracked":2,"suggestions_opened":2,"session_with_suggestions":2])
    }

    func testACheckInFromATaskThatSpansTheActivationCountsAgainstTheNewSession() async {
        let clock = UsageTestClock()
        let telemetry = telemetry(transport:nil,clock:clock)
        telemetry.scenePhase(.active)
        await telemetry.idle()
        telemetry.record(.checkinQueued)
        await leave(telemetry)
        clock.advance(4 * Self.hour)
        let (gate, open) = AsyncStream<Void>.makeStream()
        let checkIn = Task { @MainActor in
            for await _ in gate { break }
            telemetry.record(.checkinQueued)
        }
        telemetry.scenePhase(.active)
        await telemetry.idle()
        open.yield()
        await checkIn.value
        let sent = await drained(telemetry)
        XCTAssertEqual(sent,["session_started":2,"session_tracked":2,"checkin_queued":2,"session_with_checkin":2])
    }

    func testAGroupedCallSamplesOnceAndIsOneRecorderWrite() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("UsageTelemetryTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        let writer = UsageTestWriter()
        var sampled = 0
        let telemetry = UsageTelemetry(
            recorder:UsageRecorder(url:directory.appendingPathComponent("state.json"),write:writer.write),
            transport:nil,
            dimensions:{ sampled += 1; return UsageDimensions(appVersion:"1.1.0",aiStatus:.appleIntelligence,osMajor:26) },
            backgroundTask:{ work in await work() }
        )
        telemetry.scenePhase(.active)
        await telemetry.idle()
        let (writes, samples) = (writer.writes.count, sampled)

        telemetry.record([.checkinQueued,.checkinTracked,.checkinFromSuggestion])
        await telemetry.idle()

        XCTAssertEqual(writer.writes.count,writes + 1)
        XCTAssertEqual(sampled,samples + 1)
        let sent = await drained(telemetry)
        XCTAssertEqual(sent,["session_started":1,"session_tracked":1,"checkin_queued":1,"checkin_tracked":1,"checkin_from_suggestion":1,"session_with_checkin":1])
    }

    func testAPendingTriggerSendsNothingAndTheActivationFlushesOnlyWhenItStartsASession() async {
        let start = ["session_started","session_tracked"]
        let cases: [(gap: TimeInterval, flagged: Bool, expected: [[String]])] = [
            (3 * Self.hour - 1, false, [start]),
            (3 * Self.hour - 1, true, [start,["checkin_queued","session_with_checkin"]]),
            (3 * Self.hour, false, [start,["session_started","checkin_queued","session_tracked","session_with_checkin"]]),
            (3 * Self.hour, true, [start,["checkin_queued","session_with_checkin"],["session_started","checkin_queued","session_tracked"]]),
        ]
        for item in cases {
            let clock = UsageTestClock()
            let transport = CountingTransport()
            let telemetry = telemetry(transport:transport,clock:clock)
            telemetry.scenePhase(.active)
            await telemetry.idle()
            if item.flagged { telemetry.record(.checkinQueued) }
            await leave(telemetry)
            clock.advance(item.gap)
            let beforeTrigger = await transport.bodies.count
            telemetry.record(.checkinQueued)
            await telemetry.idle()
            let afterTrigger = await transport.bodies.count
            telemetry.scenePhase(.active)
            await telemetry.idle()
            let sent = await transport.bodies
            XCTAssertEqual(afterTrigger,beforeTrigger,"gap \(item.gap), flagged \(item.flagged)")
            XCTAssertEqual(names(sent),item.expected,"gap \(item.gap), flagged \(item.flagged)")
        }
    }

    func testAGroupedCallMadeWhileActiveMovesLastActiveAtEvenIfTheAppGoesInactiveFirst() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("UsageTelemetryTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        let clock = UsageTestClock()
        let writer = UsageTestWriter()
        let telemetry = UsageTelemetry(
            recorder:UsageRecorder(url:directory.appendingPathComponent("state.json"),now:{ clock.now },write:writer.write),
            transport:nil,
            dimensions:{ UsageDimensions(appVersion:"1.1.0",aiStatus:.appleIntelligence,osMajor:26) },
            backgroundTask:{ work in await work() }
        )
        telemetry.scenePhase(.active)
        await telemetry.idle()
        clock.advance(120)

        telemetry.record([.checkinQueued,.checkinTracked])
        telemetry.scenePhase(.inactive)
        await telemetry.idle()

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:try XCTUnwrap(writer.writes.last)) as? [String:Any])
        XCTAssertEqual(object["lastActiveAt"] as? Double,clock.now.timeIntervalSinceReferenceDate)
    }

    func testWithoutATransportEventsAreKeptAndNothingIsSent() async {
        let telemetry = telemetry(transport:nil)
        telemetry.scenePhase(.active)
        telemetry.record(.viewHome)
        telemetry.scenePhase(.background)
        await telemetry.idle()
        let pending = await telemetry.recorder.nextBatch()
        XCTAssertNotNil(pending)
    }
}

/// Stands in for a build from before the session flags: it reads the snapshot keeping only the
/// fields and event names that build knew, and writes it back as that build's reader would.
enum UsageOlderBuild {
    static let knownEvents: Set<String> = [
        "session_started","view_home","view_all_beers","view_beerfinder","view_tasted","view_rewards","view_queue",
        "view_pending_operations","view_missed_credit","checkin_queued","checkin_from_suggestion","queue_entry_deleted",
        "operation_retried","reward_queued","rewards_refreshed_manual","beer_rated","missed_credit_resolved","untappd_opened",
        "suggestions_opened","apple_intelligence_used","local_matching_used","fallback_deadline_expired",
        "fallback_provider_failure","fallback_invalid_output","fallback_context_budget",
    ]
    private static let knownFields: Set<String> = ["schema","installID","live","pending","lastActiveAt"]

    static func installID(_ url: URL) throws -> String {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any])
        return try XCTUnwrap(object["installID"] as? String)
    }

    static func rewrite(_ url: URL) throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any])
        var kept = object.filter { knownFields.contains($0.key) }
        kept["live"] = (object["live"] as? [[String:Any]] ?? []).compactMap { tuple -> [String:Any]? in
            let counts = (tuple["counts"] as? [String:Int] ?? [:]).filter { knownEvents.contains($0.key) && $0.value > 0 }
            guard !counts.isEmpty else { return nil }
            return tuple.merging(["counts":counts]) { $1 }
        }
        try JSONSerialization.data(withJSONObject:kept).write(to:url,options:.atomic)
    }
}
