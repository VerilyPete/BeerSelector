#if DEBUG
import Foundation

extension AppModel {
    /// Isolated, offline fixtures for screenshots/UI tests. Never read or replace an existing user's database or Keychain.
    func loadPreviewFixtures(arguments: [String] = ProcessInfo.processInfo.arguments) throws {
        let sessionFixture = arguments.firstIndex(of:"--preview-session").flatMap { arguments.indices.contains($0+1) ? arguments[$0+1] : nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("native-preview/beers.db")
        // Seed a staged database first: if seeding fails, the real account stays whole.
        let previewDB = try BeerDatabase(url:url)
        let previewSession = sessionFixture == "visitor"
            ? MemberSession(memberId:"visitor",storeId:"preview",storeName:"Fort Worth",sessionId:"visitor")
            : MemberSession(memberId:"preview",storeId:"preview",storeName:"Fort Worth",sessionId:"preview",firstName:"Beer Enthusiast")
        var beers: [Beer] = []
        let examples = [("Bell's Two Hearted","Bell's Brewery","American IPA","Draft",7.0),("Firestone Walker Parabola","Firestone Walker","Imperial Stout","Bottle",13.0),("Sierra Nevada Pale Ale","Sierra Nevada","American Pale Ale","Draft",5.6),("Weihenstephaner Hefeweissbier","Weihenstephaner","Hefeweizen","Draft",5.4),("Founders All Day IPA","Founders","Session IPA","Can",4.7),("Belgian Tasting Flight","Flying Saucer","Flight","Draft",0.0),("Lone Star Lager","Lone Star","American Lager","Can",5.6)]
        for (index,e) in examples.enumerated() {
            var b = Beer(id:String(index+1),name:e.0); b.brewer = e.1; b.brew_style = e.2; b.brew_container = e.3; b.abv = e.4 > 0 ? e.4 : nil; b.brewer_loc = "United States"; b.added_date = String(Int(Date().timeIntervalSince1970) - [0,1,3,6,6,40,2][index] * 86_400); b.brew_description = "A distinctive beer selected for the Flying Saucer taplist. Explore its aroma, character, and finish."; b.container_type = b.inferredContainer; beers.append(b)
        }
        if arguments.contains("--preview-queue-packaged") {
            // Packaging stays in the taplist name; the queue row's tag repeats it.
            beers[4].brew_name = "Founders All Day IPA (CAN)"
            beers[2].brew_name = "Sierra Nevada Pale Ale (Draft)"; beers[2].brew_container = "16oz Draft"
        }
        if let id = Self.argument("--preview-empty-description",in:arguments), let index = beers.firstIndex(where:{ $0.id == id }) {
            beers[index].brew_description = "<p>&nbsp;</p>"
        }
        var tasted: [Beer] = []
        // Pairs share a tasting date and ABVs repeat, with unknowns, so every sort order and tie is visible.
        let tastedFormat = DateFormatter(); tastedFormat.locale = Locale(identifier:"en_US_POSIX"); tastedFormat.dateFormat = "MM/dd/yyyy"
        let tastedABVs: [Double?] = [4.5,5.0,5.0,6.2,7.5,nil,9.1]
        for index in 0..<83 { var b = Beer(id:"tasted-\(index)",name:"Tasted Brew \(index+1)"); b.brewer = "Flying Saucer"; b.tasted_date = tastedFormat.string(from:Date().addingTimeInterval(-Double(index / 2) * 86_400)); b.brew_style = "IPA"; b.brew_container = "Draft"; b.abv = tastedABVs[index % tastedABVs.count]; b.container_type = "pint"; tasted.append(b) }
        // The newest tasting has a description; its neighbour's is markup with nothing to read.
        tasted[0].brew_description = "A crisp house IPA with grapefruit peel and a dry, piney finish."
        tasted[1].brew_description = "<p>&nbsp;</p>"
        let member = sessionFixture != "visitor"
        try previewDB.transaction {
            try previewDB.replaceBeers(beers); try previewDB.replaceBeers(member ? tasted : [],tasted:true)
            try previewDB.replaceRewards(member ? [Reward(id:"r1",type:"UFO Club Reward",redeemed:false),Reward(id:"r2",type:"First Flight",redeemed:true),
                                             Reward(id:"r3",type:"Birthday Pint",redeemed:false)] : [])
            try previewDB.setPreference("all_beers_api_url","preview://taplist"); try previewDB.setPreference("my_beers_api_url","preview://member"); try previewDB.setPreference("is_visitor_mode",member ? "false" : "true")
        }
        invalidatePreviewWork()
        previewFixtures = true
        // Forget the real account before the mock member is published. reload() then fills
        // these from the preview database; anything it cannot read stays empty.
        recentTastings = []; beerFeedback = []; allBeers = []; tastedBeers = []; rewards = []; operations = []; missedCredits = []; queue = []
        db = previewDB
        session = previewSession
        queue = member ? [QueueEntry(id:"q1",name:"Bell's Two Hearted",date:"Sep 10, 2026")] : []
        queueLoaded = true; queueError = nil; loadingQueue = false
        rewardsLoaded = true; rewardsError = nil; rewardsNotice = nil
        do { try reload() } catch { if sessionFixture == "first-run" { session = nil }; throw error }
        loading = false; showSettings = false
        if member, arguments.contains("--preview-tastings-undated") {
            // In memory only: reload() never reseeds a database it already seeded, so writing
            // this short history would outlive the flagged launch.
            var undated = Beer(id:"undated",name:"Undated Tasting"); undated.brewer = "Flying Saucer"; undated.brew_style = "Porter"; undated.brew_container = "Draft"; undated.abv = 5.8; undated.container_type = "pint"
            tastedBeers = Array(tastedBeers.prefix(3)) + [undated]
        }
        if sessionFixture == "first-run" { session = nil }
        if arguments.contains("--preview-recommendations") {
            UserDefaults.standard.set(true,forKey:"recommendations_enabled")
            showRecommendations = true
        }
        if let value = Self.argument("--preview-suggestions",in:arguments) {
            UserDefaults.standard.set(value == "on",forKey:"recommendations_enabled")
        }
        switch Self.argument("--preview-suggestion-mode",in:arguments) {
        case "apple-intelligence": suggestionCompatibility = { .appleIntelligence }
        case "local-matching": suggestionCompatibility = { .deviceNotEligible }
        case "off": suggestionsEnabled = { false }
        default: break
        }
        suggestionMode.refresh()
        if let value = Self.argument("--preview-ai-outcome",in:arguments),
           let outcome = PreviewRecommendationProvider.Outcome(rawValue:value) {
            recommendations.provider = PreviewRecommendationProvider(outcome:outcome)
            recommendations.ranksInPreview = true
            if outcome == .deadline { recommendations.timeout = 1 }
        }
        if let value = Self.argument("--preview-check-in-outcomes",in:arguments) {
            let names: [String:CheckInResult] = ["added":.added,"saved-for-retry":.savedForRetry,"needs-review":.needsReview,
                                                 "unavailable":.unavailable,"failed":.failed]
            recommendations.previewCheckInOutcomes = value.split(separator:",").compactMap { names[String($0)] }
        }
        if arguments.contains("--preview-queue-style") {
            queue = [
                QueueEntry(id:"q1",name:"Bell's Two Hearted",date:"Sep 12, 2026 · 12:51pm"),
                QueueEntry(id:"q2",name:"Firestone Walker Parabola (2026) (BTL)",date:"Sep 12, 2026 · 12:52pm"),
                QueueEntry(id:"q3",name:"Weihenstephaner Hefeweissbier",date:"Sep 12, 2026 · 12:53pm"),
                QueueEntry(id:"q4",name:"Bell's Two Hearted",date:"Sep 12, 2026 · 12:54pm")
            ]
            if arguments.contains("--preview-queue-packaged") {
                queue += [QueueEntry(id:"q5",name:"Founders All Day IPA (CAN)",date:"Sep 12, 2026 · 12:55pm"),
                          QueueEntry(id:"q6",name:"Sierra Nevada Pale Ale (Draft)",date:"Sep 12, 2026 · 12:56pm")]
            }
        }
        if let index = arguments.firstIndex(of:"--preview-queue-state"), arguments.indices.contains(index+1) {
            switch arguments[index+1] {
            case "loading": queue = []; queueLoaded = false; loadingQueue = true
            case "empty": queue = []
            case "long":
                // Five queued beers the taplist resolves: more than the Beerfinder's drawer shows at once.
                queue = allBeers.sorted { (Int($0.id) ?? 0) < (Int($1.id) ?? 0) }.prefix(5).enumerated().map { QueueEntry(id:"long\($0.offset + 1)",name:$0.element.brew_name,date:"Sep 12, 2026 · 12:5\($0.offset)pm") }
            case "busy": if let entry = queue.first { busyIDs.insert(entry.id) }
            case "error": queue = []; queueLoaded = false; queueError = "Couldn’t refresh your queue. Please try again."
            case "cached-error": queueError = "Couldn’t refresh your queue. Please try again."
            case "missed-credit", "missed-credit-report":
                queue = []
                session?.lastName = "Preview"; session?.cardNum = "000000"
                let day = Calendar.current.startOfDay(for:Date().addingTimeInterval(-86400))
                let queued = { (hour: Int, minute: Int) in
                    let formatter = DateFormatter(); formatter.locale = Locale(identifier:"en_US_POSIX"); formatter.dateFormat = "MMM dd, yyyy '@' hh:mm:ssa"
                    return formatter.string(from:day.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60)))
                }
                missedCredits = [MissedCreditVisit(day:day,beers:[
                    CreditLogEntry(id:"m1",name:"Firestone Walker Parabola (2026) (BTL)",queued:queued(19,42),firstSeen:day),
                    CreditLogEntry(id:"m2",name:"Weihenstephaner Hefeweissbier (Draft)",queued:queued(20,15),firstSeen:day)
                ])]
                showMissedCredit = arguments[index+1] == "missed-credit-report"
            default: break
            }
        }
        if let index = arguments.firstIndex(of:"--preview-rewards-state"), arguments.indices.contains(index+1) {
            switch arguments[index+1] {
            case "loading": rewards = []; rewardsLoaded = false; refreshing = true
            case "empty": rewards = []
            case "error": rewards = []; rewardsLoaded = false; rewardsError = "Couldn’t refresh your rewards. Please try again."
            case "cached-error": rewardsError = "Couldn’t refresh your rewards. Please try again."
            default: break
            }
        }
        switch Self.argument("--preview-list-state",in:arguments) {
        case "refreshing": refreshing = true
        case "empty": allBeers = []; tastedBeers = []
        case "long":
            // In memory only, like the undated tastings: enough beers that the Beerfinder must scroll on any device.
            allBeers += (1...40).map { index in
                var beer = Beer(id:"long-\(index)",name:"Long List Beer \(String(format:"%02d",index))"); beer.brewer = "Flying Saucer"; beer.brew_style = "Lager"; beer.brew_container = "Draft"; beer.abv = 5.0; beer.container_type = "pint"
                return beer
            }
        default: break
        }
        if arguments.contains("--preview-banners") {
            offline = true
            error = "Couldn’t refresh the taplist. Showing saved data."
            operations = [PendingOperation(id:"banner",type:"CHECK_IN_BEER",payload:["beerId":"3","beerName":"Sierra Nevada Pale Ale","memberId":"preview","storeId":"preview","storeName":"Fort Worth"],timestamp:Date().timeIntervalSince1970 * 1000,retryCount:0,status:"pending",error:nil)]
        }
        if let index = arguments.firstIndex(of:"--preview-screen"), arguments.indices.contains(index+1) {
            switch arguments[index+1] {
            case "beers": tab = .all
            case "finder": tab = .finder
            case "tasted": tab = .tasted
            case "queue": showQueue = true
            case "rewards": showRewards = true
            case "settings": showSettings = true
            case "operations":
                operations = [
                    PendingOperation(id:"foreign",type:"CHECK_IN_BEER",payload:["beerId":"1","beerName":"Saved at another location","memberId":"preview","storeId":"other","storeName":"Other Flying Saucer"],timestamp:Date().timeIntervalSince1970 * 1000,retryCount:0,status:"pending",error:nil),
                    PendingOperation(id:"failed",type:"CHECK_IN_BEER",payload:["beerId":"2","beerName":"Request needs review","memberId":"preview","storeId":"preview","storeName":"Fort Worth"],timestamp:Date().timeIntervalSince1970 * 1000,retryCount:3,status:"failed",error:"Check-in could not be confirmed."),
                    PendingOperation(id:"foreign-member",type:"CHECK_IN_BEER",payload:["beerId":"1","beerName":"Saved by another member","memberId":"someone-else","storeId":"preview","storeName":"Fort Worth"],timestamp:Date().timeIntervalSince1970 * 1000,retryCount:0,status:"pending",error:nil),
                    PendingOperation(id:"reward",type:"QUEUE_REWARD",payload:["beerId":"4","rewardType":"UFO Club Reward","memberId":"preview","storeId":"preview","storeName":"Fort Worth"],timestamp:Date().timeIntervalSince1970 * 1000,retryCount:0,status:"failed",error:nil),
                    PendingOperation(id:"no-beer",type:"CHECK_IN_BEER",payload:["beerName":"Saved without a beer ID","memberId":"preview","storeId":"preview","storeName":"Fort Worth"],timestamp:Date().timeIntervalSince1970 * 1000,retryCount:0,status:"failed",error:nil),
                    PendingOperation(id:"off-tap",type:"CHECK_IN_BEER",payload:["beerId":"999","beerName":"Rotated Off Tap IPA","memberId":"preview","storeId":"preview","storeName":"Fort Worth"],timestamp:Date().timeIntervalSince1970 * 1000,retryCount:1,status:"failed",error:"Check-in could not be confirmed."),
                    PendingOperation(id:"on-tap",type:"CHECK_IN_BEER",payload:["beerId":"3","beerName":"Sierra Nevada Pale Ale","memberId":"preview","storeId":"preview","storeName":"Fort Worth"],timestamp:Date().timeIntervalSince1970 * 1000,retryCount:1,status:"failed",error:"Check-in could not be confirmed.")
                ]
                showOperations = true
            default: tab = .home
            }
        }
    }

    private static func argument(_ flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of:flag), arguments.indices.contains(index+1) else { return nil }
        return arguments[index+1]
    }
}

/// Offline stand-in for the on-device model: no inference and no network, so
/// every Apple Intelligence outcome can be launched and screenshotted.
@MainActor
final class PreviewRecommendationProvider: RecommendationProvider {
    enum Outcome: String {
        case success
        case providerFailure = "provider-failure"
        case invalidOutput = "invalid-output"
        case deadline
        case contextBudget = "context-budget"
    }
    let outcome: Outcome
    init(outcome: Outcome) { self.outcome = outcome }
    func rank(history: [Beer], candidates: [BeerSuggestion]) async throws -> [String] {
        switch outcome {
        case .success: return candidates.prefix(3).reversed().map(\.id)
        case .providerFailure: throw RecommendationUnavailable.model
        case .invalidOutput: return ["preview-not-on-taplist"]
        case .deadline: try await Task.sleep(for:.seconds(30)); return []
        case .contextBudget: throw RecommendationUnavailable.contextBudget
        }
    }
}
#endif
