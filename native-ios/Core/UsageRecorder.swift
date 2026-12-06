import Foundation

enum UsagePhase: Sendable { case active, inactive, background }

struct UsageDimensions: Hashable, Sendable {
    let appVersion: String
    let aiStatus: UsageAIStatus
    let osMajor: Int
}

/// A frozen batch is sent byte for byte as it was encoded, and never changed after freezing.
struct UsagePendingBatch: Equatable, Sendable, Codable {
    let batchID: UUID
    let createdAt: Date
    let body: Data
}

struct UsageState: Equatable, Sendable {
    struct Tuple: Equatable, Sendable {
        let dimensions: UsageDimensions
        let since: Date
        let counts: [UsageEvent:Int]
    }
    static let maxCountPerEvent = 500
    static let pendingLifetime: TimeInterval = 7 * 24 * 3600

    static let sessionGap: TimeInterval = 3 * 3600

    /// The per-session flag each trigger earns the first time it is recorded in a tracked session.
    static let flags: [UsageEvent:UsageEvent] = [.checkinQueued:.sessionWithCheckin,.suggestionsOpened:.sessionWithSuggestions]

    let installID: UUID
    let live: [Tuple]
    let pending: UsagePendingBatch?
    /// Nil when the current session was not started by a build that tracks flags.
    let trackedFlags: Set<UsageEvent>?
    let lastActiveAt: Date?

    init(installID: UUID, live: [Tuple], pending: UsagePendingBatch?, trackedFlags: Set<UsageEvent>?, lastActiveAt: Date? = nil) {
        self.installID = installID; self.live = live; self.pending = pending; self.trackedFlags = trackedFlags; self.lastActiveAt = lastActiveAt
    }

    /// Counts the events in one state change, with any session flag they earn.
    func recording(_ events: [UsageEvent], dimensions: UsageDimensions, now: Date) -> Self {
        let (counted, flags) = events.reduce(([UsageEvent](), trackedFlags)) { result, event in
            guard let flag = Self.flags[event], let tracked = result.1, !tracked.contains(flag) else { return (result.0 + [event], result.1) }
            return (result.0 + [event,flag], tracked.union([flag]))
        }
        guard let index = live.firstIndex(where: { $0.dimensions == dimensions }) else {
            let counts = counted.reduce(into:[UsageEvent:Int]()) { $0[$1, default:0] += 1 }
            return Self(installID:installID,live:live + [Tuple(dimensions:dimensions,since:now,counts:counts)],pending:pending,trackedFlags:flags,lastActiveAt:lastActiveAt)
        }
        let tuple = live[index]
        let counts = counted.reduce(into:tuple.counts) { $0[$1, default:0] += 1 }
        var next = live
        next[index] = Tuple(dimensions:tuple.dimensions,since:tuple.since,counts:counts)
        return Self(installID:installID,live:next,pending:pending,trackedFlags:flags,lastActiveAt:lastActiveAt)
    }

    func startingSession(dimensions: UsageDimensions, now: Date) -> Self {
        Self(installID:installID,live:live,pending:pending,trackedFlags:[],lastActiveAt:lastActiveAt)
            .recording([.sessionStarted,.sessionTracked],dimensions:dimensions,now:now)
    }

    func expiring(now: Date) -> Self {
        guard let pending, now.timeIntervalSince(pending.createdAt) > Self.pendingLifetime else { return self }
        return Self(installID:installID,live:live,pending:nil,trackedFlags:trackedFlags,lastActiveAt:lastActiveAt)
    }

    func freezing(now: Date, batchID: UUID) throws -> Self {
        guard pending == nil, let oldest = live.indices.min(by: { live[$0].since < live[$1].since }) else { return self }
        let tuple = live[oldest]
        let taken = UsageEvent.allCases.compactMap { event in
            tuple.counts[event].map { UsageEventCount(event:event,count:min($0,Self.maxCountPerEvent)) }
        }
        let remainder = tuple.counts.compactMapValues { $0 > Self.maxCountPerEvent ? $0 - Self.maxCountPerEvent : nil }
        let body = try UsageBatch(installID:installID,batchID:batchID,appVersion:tuple.dimensions.appVersion,
                                  aiStatus:tuple.dimensions.aiStatus,osMajor:tuple.dimensions.osMajor,events:taken).encoded()
        var next = live
        if remainder.isEmpty { next.remove(at:oldest) }
        else { next[oldest] = Tuple(dimensions:tuple.dimensions,since:tuple.since,counts:remainder) }
        return Self(installID:installID,live:next,pending:UsagePendingBatch(batchID:batchID,createdAt:now,body:body),trackedFlags:trackedFlags,lastActiveAt:lastActiveAt)
    }

    func active(at now: Date) -> Self {
        Self(installID:installID,live:live,pending:pending,trackedFlags:trackedFlags,lastActiveAt:now)
    }

    func startsSession(at now: Date) -> Bool {
        lastActiveAt.map { now.timeIntervalSince($0) >= Self.sessionGap } ?? true
    }

    func acknowledging(_ batchID: UUID) -> Self {
        guard pending?.batchID == batchID else { return self }
        return Self(installID:installID,live:live,pending:nil,trackedFlags:trackedFlags,lastActiveAt:lastActiveAt)
    }
}

/// Owns the persisted usage state. Every change is one atomic snapshot write, so a crash leaves
/// either the old state or the new one. Freezing and acknowledging a batch apply in memory only
/// after they reach disk, so a batch is never sent unless it was saved. A count whose write fails
/// stays in memory and is saved by the next successful write.
actor UsageRecorder {
    static let defaultURL = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("Usage/state.json")

    private let url: URL
    private let now: @Sendable () -> Date
    private let newID: @Sendable () -> UUID
    private let write: @Sendable (Data, URL) throws -> Void
    private var loaded: UsageState?
    private var unsaved = false
    private var flushing = false
    private var phase = UsagePhase.background
    private var pendingDecision = true
    static let maxBatchesPerFlush = 5

    init(url: URL = UsageRecorder.defaultURL, now: @escaping @Sendable () -> Date = { Date() }, newID: @escaping @Sendable () -> UUID = { UUID() },
         write: @escaping @Sendable (Data, URL) throws -> Void = { try $0.write(to:$1,options:.atomic) }) {
        self.url = url; self.now = now; self.newID = newID; self.write = write
    }

    /// `whileActive` is whether the app was in the foreground when the user acted. Only such events
    /// move `lastActiveAt`, and never before the session decision for this return has run.
    /// Counts every event of one user action in one state change, so one snapshot write.
    func record(_ events: [UsageEvent], dimensions: UsageDimensions, whileActive: Bool = false) {
        guard !events.isEmpty else { return }
        let recorded = state().recording(events,dimensions:dimensions,now:now())
        _ = commit(whileActive && phase == .active && !pendingDecision ? recorded.active(at:now()) : recorded,keepIfUnsaved:true)
    }

    /// Runs the session decision on the first `.active` after launch or after a background.
    /// Returns true when that decision started a session.
    @discardableResult func phaseChanged(_ next: UsagePhase, dimensions: UsageDimensions) -> Bool {
        let previous = phase
        phase = next
        switch next {
        case .inactive:
            return false
        case .background:
            if previous != .background && !pendingDecision { _ = commit(state().active(at:now()),keepIfUnsaved:true) }
            pendingDecision = true
            return false
        case .active:
            guard pendingDecision else { return false }
            pendingDecision = false
            let current = state()
            let starts = current.startsSession(at:now())
            let decided = starts ? current.startingSession(dimensions:dimensions,now:now()) : current
            _ = commit(decided.active(at:now()),keepIfUnsaved:true)
            return starts
        }
    }

    /// The once-a-minute refresh while active, so a crash loses at most about a minute.
    func refreshActivity() {
        guard phase == .active, !pendingDecision else { return }
        _ = commit(state().active(at:now()),keepIfUnsaved:true)
    }

    /// The batch to send: the pending one if any, otherwise a newly frozen one. Nil when there is
    /// nothing to send or the freeze could not be saved.
    func nextBatch() -> UsagePendingBatch? {
        let expired = state().expiring(now:now())
        let next = expired.pending == nil ? ((try? expired.freezing(now:now(),batchID:newID())) ?? expired) : expired
        guard commit(next) else { return nil }
        return next.pending
    }

    @discardableResult func acknowledge(_ batchID: UUID) -> Bool {
        commit(state().acknowledging(batchID))
    }

    /// Sends the pending batch, then drains further batches after each acceptance, up to
    /// `maxBatchesPerFlush`. Any failure ends the flush; the next flush resends the same batch.
    /// A flush started while another is sending does nothing.
    func flush(via transport: any UsageTransport) async {
        guard !flushing else { return }
        flushing = true
        defer { flushing = false }
        for _ in 0..<Self.maxBatchesPerFlush {
            guard let batch = nextBatch() else { return }
            guard await transport.send(batch.body) == .accepted, acknowledge(batch.batchID) else { return }
        }
    }

    private func state() -> UsageState {
        if let loaded { return loaded }
        let state = UsageSnapshot.read(url) ?? UsageState(installID:newID(),live:[],pending:nil,trackedFlags:nil)
        loaded = state
        return state
    }

    private func commit(_ next: UsageState, keepIfUnsaved: Bool = false) -> Bool {
        guard next != state() || unsaved else { return true }
        do {
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try write(UsageSnapshot(next).encoded(),url)
            loaded = next
            unsaved = false
            return true
        } catch {
            if keepIfUnsaved { loaded = next; unsaved = true }
            return false
        }
    }
}

extension UsageRecorder {
    func record(_ event: UsageEvent, dimensions: UsageDimensions, whileActive: Bool = false) {
        record([event],dimensions:dimensions,whileActive:whileActive)
    }
}

/// On-disk form. Event and status names are stored as strings, so a snapshot written by another
/// app version still loads: names this build doesn't know are dropped instead of losing the install ID.
private struct UsageSnapshot: Codable {
    struct Tuple: Codable {
        let appVersion: String
        let aiStatus: String
        let osMajor: Int
        let since: Date
        let counts: [String:Int]
    }
    var schema = 1
    let installID: UUID
    let live: [Tuple]
    let pending: UsagePendingBatch?
    let trackedFlags: [String]?
    let lastActiveAt: Date?

    init(_ state: UsageState) {
        installID = state.installID
        pending = state.pending
        trackedFlags = state.trackedFlags.map { $0.map(\.rawValue).sorted() }
        lastActiveAt = state.lastActiveAt
        live = state.live.map {
            Tuple(appVersion:$0.dimensions.appVersion,aiStatus:$0.dimensions.aiStatus.rawValue,osMajor:$0.dimensions.osMajor,
                  since:$0.since,counts:Dictionary(uniqueKeysWithValues:$0.counts.map { ($0.key.rawValue,$0.value) }))
        }
    }

    func encoded() throws -> Data { try JSONEncoder().encode(self) }

    static func read(_ url: URL) -> UsageState? {
        guard let data = try? Data(contentsOf:url), let snapshot = try? JSONDecoder().decode(Self.self,from:data), snapshot.schema == 1 else { return nil }
        let live = snapshot.live.compactMap { tuple -> UsageState.Tuple? in
            guard let status = UsageAIStatus(rawValue:tuple.aiStatus) else { return nil }
            let counts = Dictionary(uniqueKeysWithValues:tuple.counts.compactMap { key, value in
                UsageEvent(rawValue:key).flatMap { value > 0 ? ($0, value) : nil }
            })
            guard !counts.isEmpty else { return nil }
            return UsageState.Tuple(dimensions:UsageDimensions(appVersion:tuple.appVersion,aiStatus:status,osMajor:tuple.osMajor),since:tuple.since,counts:counts)
        }
        return UsageState(installID:snapshot.installID,live:live,pending:snapshot.pending,trackedFlags:snapshot.trackedFlags.map { Set($0.compactMap(UsageEvent.init(rawValue:))) },lastActiveAt:snapshot.lastActiveAt)
    }
}
