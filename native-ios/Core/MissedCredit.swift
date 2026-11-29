import Foundation

extension QueueEntry {
    // Separate only recognized serving labels; parentheses in a beer's actual name stay intact.
    static func serving(of name: String) -> (name: String, container: String?) {
        guard let range = name.range(of:#"(?i)\s+\((draft|can|cans|btl|bottle|bottles|flight)\)$"#,options:.regularExpression) else {
            return (name,nil)
        }
        let container = String(name[range].trimmingCharacters(in:.whitespaces).dropFirst().dropLast())
        return (String(name[..<range.lowerBound]),container.lowercased() == "btl" ? "Bottle" : container)
    }
}

/// Queue rows carry no beer ID, so a row names a taplist beer only when its
/// cleaned name equals exactly one taplist name. Never a substring: Saucer's
/// taplist nests names such as "Duvel", "Duvel 666" and "Duvel 666 (BTL)".
struct QueueResolution: Equatable {
    var beers: [String: Beer] = [:]
    var ids: Set<String> { Set(beers.values.map(\.id)) }
    func beer(for cid: String) -> Beer? { beers[cid] }
}
/// A beer in the Beerfinder's queued group, identified by its beer ID (the group lists each beer once).
/// A just-queued beer has no row yet, so no position.
struct QueuedFinderBeer: Identifiable, Equatable {
    let id: String
    let position: String
    let beer: Beer
    /// The Saucer row whose position the card shows, which Delete removes; nil while the beer is NEW.
    var entry: QueueEntry? = nil
}
enum QueueNames {
    /// Unicode case folding, so "Weißbier" and "WEISSBIER" are one name.
    static func key(_ name: String) -> String { BeerName.clean(name).folding(options:.caseInsensitive,locale:Locale(identifier:"en_US_POSIX")) }
    static func resolve(queue: [QueueEntry], taplist: [Beer]) -> QueueResolution {
        guard !queue.isEmpty else { return QueueResolution() }
        let index = Dictionary(grouping:taplist) { key($0.brew_name) }
        return QueueResolution(beers:queue.reduce(into:[:]) { beers, entry in
            if let matches = index[key(entry.name)], matches.count == 1 { beers[entry.id] = matches[0] }
        })
    }
}

/// A queue entry as first observed by this device. The upstream queue forgets
/// uncredited beers after about a day, so this log is the member's only record.
struct CreditLogEntry: Equatable, Identifiable {
    var id: String; var name: String; var queued: String; var firstSeen: Date
}
struct MissedCreditVisit: Equatable, Identifiable {
    var day: Date; var beers: [CreditLogEntry]
    var id: Date { day }
}
enum MissedCredit {
    /// Servers verify when the tab closes; until then a queued beer is not yet missed.
    static let grace: TimeInterval = 6 * 3600
    static let retention: TimeInterval = 30 * 24 * 3600

    // Saucer keeps packaging in the beer name: "Duvel" is the draft SKU and
    // "Duvel (BTL)" is a different beer. Only a draft label is the queue's own.
    static func visits(log: [CreditLogEntry], tasted: [Beer], now: Date, calendar: Calendar = .current) -> [MissedCreditVisit] {
        let credited = Set(credited(log:log,tasted:tasted))
        let missed = log.compactMap { entry -> (CreditLogEntry,Date,Date)? in
            guard !credited.contains(entry.id) else { return nil }
            let (queuedAt,day) = queuedTime(entry,calendar:calendar)
            return now.timeIntervalSince(queuedAt) >= grace ? (entry,queuedAt,day) : nil
        }
        return Dictionary(grouping:missed) { $0.2 }
            .map { day,beers in MissedCreditVisit(day:day,beers:beers.sorted { ($0.1,$0.0.id) < ($1.1,$1.0.id) }.map(\.0)) }
            .sorted { $0.day > $1.day }
    }
    /// Ids of logged beers that now appear in Tasted Brews.
    static func credited(log: [CreditLogEntry], tasted: [Beer]) -> [String] {
        let names = Set(tasted.map { key($0.brew_name) })
        return log.filter { entry in
            names.contains(key(entry.name)) ||
                names.contains(key(entry.name.replacingOccurrences(of:#"(?i)\s+\((draft|draught)\)$"#,with:"",options:.regularExpression)))
        }.map(\.id)
    }
    /// The check-in time from Saucer's timestamp, or nil when it only gave a date.
    static func checkInTime(of entry: CreditLogEntry, calendar: Calendar = .current) -> Date? {
        formatter("MMM dd, yyyy '@' hh:mm:ssa",calendar:calendar).date(from:entry.queued)
    }
    private static func formatter(_ format: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX"); formatter.calendar = Calendar(identifier:.gregorian); formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }
    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    }
    private static func queuedTime(_ entry: CreditLogEntry, calendar: Calendar) -> (Date,Date) {
        if let time = checkInTime(of:entry,calendar:calendar) { return (time,calendar.startOfDay(for:time)) }
        if let day = formatter("MMM dd, yyyy",calendar:calendar).date(from:entry.queued) { return (entry.firstSeen,calendar.startOfDay(for:day)) }
        return (entry.firstSeen,calendar.startOfDay(for:entry.firstSeen))
    }
}

extension BeerDatabase {
    func setupCreditLog() throws {
        try execute("CREATE TABLE IF NOT EXISTS credit_log(account TEXT NOT NULL,id TEXT NOT NULL,name TEXT NOT NULL,queued TEXT NOT NULL,first_seen REAL NOT NULL,dismissed INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(account,id))")
    }
    func recordQueue(_ entries: [QueueEntry], account: String, seenAt: Date) throws {
        guard !account.isEmpty else { return }
        for entry in entries {
            try execute("INSERT INTO credit_log(account,id,name,queued,first_seen) VALUES(?,?,?,?,?) ON CONFLICT(account,id) DO NOTHING",[account,entry.id,entry.name,entry.date,String(seenAt.timeIntervalSince1970)])
        }
        try execute("DELETE FROM credit_log WHERE first_seen<?",[String(seenAt.timeIntervalSince1970 - MissedCredit.retention)])
    }
    func creditLog(account: String) throws -> [CreditLogEntry] {
        try rows("SELECT id,name,queued,first_seen FROM credit_log WHERE account=? AND dismissed=0 ORDER BY first_seen,id",[account]).map {
            CreditLogEntry(id:$0["id"] ?? "",name:BeerName.clean($0["name"] ?? ""),queued:$0["queued"] ?? "",firstSeen:Date(timeIntervalSince1970:Double($0["first_seen"] ?? "") ?? 0))
        }
    }
    func dismissCredit(ids: [String], account: String) throws {
        for id in ids { try execute("UPDATE credit_log SET dismissed=1 WHERE account=? AND id=?",[account,id]) }
    }
    func forgetCreditLog() throws { try execute("DELETE FROM credit_log") }
}
