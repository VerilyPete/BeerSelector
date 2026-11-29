import SwiftUI

struct JourneyPanel: View {
    let count: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    private var progress: Double { min(max(Double(count) / 200,0),1) }
    var body: some View {
        ChromePanel(padding:20,riveted:true) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:20) { details; ring }
                VStack(alignment:.leading,spacing:20) { details; ring.frame(maxWidth:.infinity) }
            }.frame(minHeight:174)
        }.accessibilityElement(children:.ignore)
            .accessibilityLabel("Your journey: \(count) of 200 beers tasted, \(max(200-count,0)) remaining")
    }
    private var details: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("YOUR JOURNEY").font(Robo.mono(9)).tracking(3).foregroundStyle(Robo.steel)
            Text("\(count) of 200 beers tasted").font(Robo.title(15)).fixedSize(horizontal:false,vertical:true)
            Text(count >= 200 ? "Plate Complete!" : "\(200-count) more to go").font(Robo.mono()).foregroundStyle(Robo.steel)
        }.frame(minWidth:typeSize.isAccessibilitySize ? 220 : 130,maxWidth:.infinity,alignment:.leading)
    }
    private var ring: some View {
        VStack(spacing:12) {
            ZStack {
                Circle().stroke(Robo.metal([(0xE8ECF0,0),(0x6B727B,0.5),(0xD4D8DD,1)]),lineWidth:4).padding(5)
                Circle().stroke(Robo.border,lineWidth:2).padding(9)
                Circle().stroke(Robo.cyan.opacity(0.12),lineWidth:10).padding(15)
                Circle().trim(from:0,to:progress).stroke(Robo.cyan,style:StrokeStyle(lineWidth:10,lineCap:.round)).rotationEffect(.degrees(-90)).padding(15)
                if !typeSize.isAccessibilitySize { progressLabel }
            }.frame(width:130,height:130)
            if typeSize.isAccessibilitySize { progressLabel }
        }
    }
    private var progressLabel: some View {
        VStack(spacing:2) {
            Text("\(Int(progress * 100))%").font(Robo.bold(28))
            Text("COMPLETE").font(Robo.mono(8)).tracking(1)
        }.foregroundStyle(Robo.cyan).fixedSize(horizontal:false,vertical:true)
    }
}

struct MilestoneStrip: View {
    let count: Int
    var size: CGFloat = 13
    var body: some View {
        HStack(spacing:10) {
            ForEach([50,100,150,200],id:\.self) { milestone in
                let fill = MilestoneProgress.fill(count:count,milestone:milestone)
                let label = Text("\(milestone)").font(Robo.bold(size + 6)).frame(maxWidth:.infinity,minHeight:size + 27)
                label.foregroundStyle(Robo.text)
                    .overlay {
                        label.foregroundStyle(Robo.background)
                            .background(Robo.cyan).overlay(Scanlines())
                            .mask(alignment:.leading) {
                                GeometryReader { box in Rectangle().frame(width:box.size.width * fill) }
                            }
                    }
                    .clipShape(RoundedRectangle(cornerRadius:8))
                    .background(Robo.display,in:RoundedRectangle(cornerRadius:8))
                    .padding(2).background(Robo.chrome,in:RoundedRectangle(cornerRadius:10)) // The teal fill is the only "reached" signal.
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(.white.opacity(0.188),lineWidth:1))
                    .accessibilityLabel("\(milestone) beers, " + (fill >= 1 ? "achieved" : fill > 0 ? "\(MilestoneProgress.percent(count:count,milestone:milestone)) percent of the way" : "not yet achieved"))
            }
        }
    }
}

enum MilestoneProgress {
    static func fill(count: Int,milestone: Int) -> Double {
        min(max(Double(count - (milestone - 50)) / 50,0),1)
    }
    static func percent(count: Int,milestone: Int) -> Int {
        Int((fill(count:count,milestone:milestone) * 100).rounded())
    }
}

struct RewardsScreen: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State var selected: Reward?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    if model.isMember {
                        JourneyPanel(count:model.tastedBeers.count)
                        MilestoneStrip(count:model.tastedBeers.count)
                    }
                    LabelPlate(title:"REWARD LOG")
                    if model.refreshing { ProgressView("Loading rewards…").font(Robo.mono()).accessibilityIdentifier("rewards-loading") }
                    if let error = model.rewardsError {
                        VStack(alignment:.leading,spacing:12) {
                            Text(error).font(Robo.body(14)).foregroundStyle(Robo.textPrimary)
                            if !model.rewards.isEmpty { Text("Showing saved rewards.").font(Robo.body(13)).foregroundStyle(Robo.textSecondary) }
                            Button("Refresh Rewards") { Task { await model.refreshRewardsManually() } }.buttonStyle(BeerControlStyle()).disabled(model.refreshing)
                            Button("Read Saved Rewards") { model.retrySavedRewards() }.buttonStyle(BeerControlStyle())
                        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).contentCard().accessibilityIdentifier("rewards-error")
                    }
                    if !model.isMember { empty("Members Only","Rewards are exclusive to UFO Club members. Log in to view and claim your rewards!") }
                    else if model.rewards.isEmpty && model.rewardsLoaded && !model.refreshing && model.rewardsError == nil { empty("No Rewards Yet","Keep tasting new beers to earn rewards!") }
                    ForEach(model.rewards) { reward in
                        Button {
                            if reward.redeemed { model.rewardsNotice = "This reward has already been claimed." }
                            else { selected = reward }
                        } label: {
                                // Redeemed rows are muted with explicit, readable colors rather than opacity.
                                HStack(spacing:14) {
                                    Image(systemName:reward.redeemed ? "checkmark.circle" : "gift")
                                        .font(.system(size:20)).foregroundStyle(reward.redeemed ? Robo.textSecondary : Robo.cyan)
                                        .frame(width:40,height:40).background(Robo.background,in:RoundedRectangle(cornerRadius:12))
                                        .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(Color.white.opacity(0.2),lineWidth:1))
                                    VStack(alignment:.leading,spacing:6) {
                                        Text(reward.type).font(Robo.title(15)).foregroundStyle(reward.redeemed ? Robo.textSecondary : Robo.textPrimary)
                                        if !reward.redeemed { Text("Tap to add to your queue").font(Robo.body(13)).foregroundStyle(Robo.textSecondary) }
                                        Text(reward.redeemed ? "REDEEMED" : "AVAILABLE").font(Robo.mono(9)).tracking(2)
                                            .foregroundStyle(reward.redeemed ? Robo.steel : Robo.cyan)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                    if model.busyIDs.contains(reward.id) { ProgressView() } else { Image(systemName:"chevron.right").foregroundStyle(Robo.textSecondary) }
                                }.padding(.horizontal,16).padding(.vertical,14)
                                    .contentCard()
                        }.multilineTextAlignment(.leading).disabled(model.busyIDs.contains(reward.id)).accessibilityIdentifier("reward-\(reward.id)")
                    }
                }.padding(18).frame(maxWidth:760).frame(maxWidth:.infinity)
            }.refreshable { await model.refreshRewardsManually() }.background(Robo.background).foregroundStyle(Robo.text)
                .navigationTitle("Rewards").navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge:.top,spacing:0) { ChromeScreenHeader(title:"Rewards",close:{ dismiss() },refresh:{ Task { await model.refreshRewardsManually() } },refreshing:model.refreshing) }
                .task { if !model.rewardsLoaded { await model.refreshRewards() } }
                .toolbar(.hidden,for:.navigationBar)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Done") { dismiss() } } }
                .alert(selected == nil ? "Rewards" : "Queue Reward",isPresented:Binding(get:{ selected != nil || model.rewardsNotice != nil },set:{ if !$0 { selected = nil; model.rewardsNotice = nil } })) {
                    if let reward = selected {
                        Button("Queue It!") { selected = nil; Task { await model.queueReward(reward) } }
                        Button("Cancel",role:.cancel) { selected = nil }
                    } else { Button("OK") { model.rewardsNotice = nil } }
                } message: { Text(selected?.type ?? model.rewardsNotice ?? "") }
        }.tint(Robo.cyan).noticeAlert(.rewards,model:model,blocked:selected != nil || model.rewardsNotice != nil)
    }
    private func empty(_ title: String,_ message: String) -> some View { VStack(spacing:12) { Image(systemName:"gift").font(.system(size:48)); Text(title).font(Robo.bold(20)).foregroundStyle(Robo.textPrimary); Text(message).font(Robo.body(14)).foregroundStyle(Robo.textSecondary).multilineTextAlignment(.center) }.frame(maxWidth:.infinity).padding(.vertical,40) }
}
struct QueueScreen: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var deletion: QueueEntry?
    @State private var expandedCID: String?
    var body: some View {
        let resolution = model.queueResolution
        NavigationStack {
            ScrollView {
                LazyVStack(spacing:12) {
                    if model.loadingQueue {
                        ProgressView("Loading your queue…").font(Robo.mono()).tint(Robo.cyan).padding()
                            .accessibilityIdentifier("queue-loading")
                    }
                    if let error = model.queueError {
                        VStack(alignment:.leading,spacing:12) {
                            Text(error).font(Robo.body(14)).foregroundStyle(Robo.textPrimary)
                            if !model.queue.isEmpty { Text("Showing the last loaded queue.").font(Robo.body(13)).foregroundStyle(Robo.textSecondary) }
                            Button("Refresh Queue") { Task { await model.refreshQueueAndCredits() } }
                                .buttonStyle(BeerControlStyle()).disabled(model.loadingQueue)
                                .accessibilityIdentifier("queue-retry")
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
                            .contentCard().accessibilityIdentifier("queue-error")
                    }
                    if !model.missedCredits.isEmpty {
                        MissedCreditBanner(visits:model.missedCredits) { model.showMissedCredit = true }
                    }
                    if model.queue.isEmpty && model.queueLoaded && !model.loadingQueue && model.queueError == nil {
                        Text("No beers in your queue").font(Robo.title(18)).padding(40).accessibilityIdentifier("queue-empty")
                    }
                    if !model.queue.isEmpty {
                        Text("\(model.queue.count) \(model.queue.count == 1 ? "BEER" : "BEERS") QUEUED")
                            .font(Robo.mono(10)).tracking(1.4).foregroundStyle(QueueChrome.secondary)
                            .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)
                    }
                    ForEach(Array(model.queue.enumerated()),id:\.element.id) { index,entry in
                        QueueBeerCard(entry:entry,position:index + 1,busy:model.busyIDs.contains(entry.id),beer:resolution.beer(for:entry.id),
                                      expanded:expandedCID == entry.id,toggle:{
                            withAnimation(reducedMotion ? nil : .easeInOut(duration:0.2)) { expandedCID = expandedCID == entry.id ? nil : entry.id }
                        }) { deletion = entry }
                    }
                }.padding(18).frame(maxWidth:760).frame(maxWidth:.infinity)
            }.refreshable { await model.refreshQueueAndCredits() }.background(Robo.background).foregroundStyle(Robo.text)
                .navigationTitle("Your Beer Queue").navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge:.top,spacing:0) {
                    ChromeScreenHeader(title:"Queue",close:{ dismiss() },refresh:{ Task { await model.refreshQueueAndCredits() } },refreshing:model.loadingQueue)
                }
                .toolbar(.hidden,for:.navigationBar)
                .task { await model.refreshQueueAndCredits() }
                .sheet(isPresented:$model.showMissedCredit) { MissedCreditScreen().environmentObject(model) }
                .noticeAlert(.queue,model:model,blocked:deletion != nil)
                .alert("Delete queued beer?",isPresented:Binding(get:{ deletion != nil },set:{ if !$0 { deletion = nil } })) {
                    if let entry = deletion { Button("Delete",role:.destructive) { Task { await model.deleteQueueEntry(entry) }; deletion = nil } }
                    Button("Cancel",role:.cancel) { deletion = nil }
                } message: { Text(deletion?.name ?? "") }
        }.tint(Robo.cyan)
    }
}
/// Deletes one queue row, after the caller's "Delete queued beer?" confirmation.
struct QueueDeleteButton: View {
    let name: String
    let busy: Bool
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            Group {
                if busy { ProgressView().tint(QueueChrome.secondary) }
                else { Image(systemName:"trash").font(.system(size:16,weight:.medium)).foregroundStyle(Robo.color(0xDB8F91)) }
            }
            .frame(width:32,height:32)
            .background(Robo.color(0x241C20),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Robo.color(0x614044).opacity(0.6),lineWidth:1))
            .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy)
            .accessibilityLabel("Delete \(name) from queue")
            .accessibilityHint("Asks for confirmation")
            .accessibilityValue(busy ? "Removing" : "")
    }
}
private struct QueueBeerCard: View {
    let entry: QueueEntry
    let position: Int
    let busy: Bool
    /// The taplist beer this row resolves to, if exactly one matches its name.
    let beer: Beer?
    let expanded: Bool
    let toggle: () -> Void
    let remove: () -> Void
    @EnvironmentObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let details = QueueEntry.serving(of:entry.name)
        VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.top,spacing:12) {
                if !typeSize.isAccessibilitySize {
                    Text(String(format:"%02d",position)).font(Robo.mono(11))
                        .foregroundStyle(QueueChrome.secondary)
                        .frame(width:32,height:32)
                        .background(QueueChrome.background,in:RoundedRectangle(cornerRadius:10))
                        .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(QueueChrome.metal.opacity(0.4),lineWidth:1))
                        .padding(.top,2).accessibilityHidden(true)
                }
                if beer != nil {
                    Button(action:toggle) {
                        HStack(alignment:.top,spacing:8) {
                            summary(details)
                            Image(systemName:"chevron.down").font(.system(size:13,weight:.semibold)).foregroundStyle(QueueChrome.secondary)
                                .rotationEffect(.degrees(expanded ? 180 : 0)).padding(.top,4).accessibilityHidden(true)
                        }.frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).multilineTextAlignment(.leading)
                        .accessibilityIdentifier("queue-item-\(entry.id)").accessibilityValue(expanded ? "Expanded" : "Collapsed")
                        .accessibilityHint(expanded ? "Hides details" : "Shows details")
                } else {
                    VStack(alignment:.leading,spacing:10) {
                        summary(details)
                        Text("Details unavailable").font(Robo.mono(10)).foregroundStyle(QueueChrome.secondary)
                    }.accessibilityElement(children:.combine)
                }
                QueueDeleteButton(name:entry.name,busy:busy,action:remove).accessibilityIdentifier("queue-delete-\(entry.id)")
            }
            if expanded, let beer {
                QueueBeerDetails(beer:beer,tag:details.container).accessibilityIdentifier("queue-details-\(entry.id)")
            }
        }
        .padding(14)
        .contentCard()
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("queue-card-\(entry.id)")
    }
    private func summary(_ details: (name: String, container: String?)) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text(details.name).font(Robo.title(17)).foregroundStyle(QueueChrome.text)
                .fixedSize(horizontal:false,vertical:true)
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8)) : AnyLayout(HStackLayout(alignment:.firstTextBaseline,spacing:9))) {
                if let container = details.container {
                    Text(container.uppercased()).font(Robo.mono(9)).tracking(0.6)
                        .foregroundStyle(Robo.textSecondary).padding(.horizontal,7).padding(.vertical,4)
                        .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(Color.white.opacity(0.2),lineWidth:1))
                        .fixedSize(horizontal:!typeSize.isAccessibilitySize,vertical:true)
                }
                Text(entry.date.isEmpty ? "Date unavailable" : entry.date)
                    .font(Robo.mono(10)).foregroundStyle(QueueChrome.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
/// What a resolved queue row adds when it opens: only what the row doesn't already show.
private struct QueueBeerDetails: View {
    let beer: Beer
    /// The row's own container tag, from a "(BTL)"-style suffix.
    let tag: String?
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Divider().overlay(Robo.hairline)
            if !beer.brewer.isEmpty { Text(beer.brewer).font(Robo.body(13)).foregroundStyle(Robo.textSecondary) }
            BeerStyleLine(beer:beer,container:!Self.tagRepeats(tag,container:beer.brew_container),wraps:true)
            if let abv = beer.abv { Text("\(abv.formatted())% ABV").font(Robo.mono(10)).foregroundStyle(Robo.textSecondary) }
            BeerExpandedDetails(beer:beer,dateLabel:"Added")
            Button("UNTAPPD") { model.openUntappd(beer) }.buttonStyle(BeerControlStyle(appearance:.outline)).accessibilityIdentifier("untappd-\(beer.id)")
        }.accessibilityElement(children:.contain)
    }
    /// "Can" repeats a CAN tag; "16oz Draft" adds the serving size to a DRAFT tag.
    static func tagRepeats(_ tag: String?, container: String) -> Bool {
        guard let tag else { return false }
        return tag.caseInsensitiveCompare(container) == .orderedSame
    }
}

struct OperationsScreen: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var retry: PendingOperation?
    @State private var removal: PendingOperation?
    @State private var confirmClear = false
    @State private var expandedID: String?
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:12) {
                    if model.operations.isEmpty { Text("No pending operations").font(Robo.title()).padding(40) }
                    ForEach(model.operations) { operation in
                        let title = operation.payload["beerName"] ?? operation.payload["rewardType"] ?? operation.type
                        let beer = model.operationBeer(operation)
                        let expanded = beer != nil && expandedID == operation.id
                        VStack(alignment:.leading,spacing:0) {
                            VStack(alignment:.leading,spacing:8) {
                                if beer != nil {
                                    Button {
                                        withAnimation(reducedMotion ? nil : .easeInOut(duration:0.2)) { expandedID = expandedID == operation.id ? nil : operation.id }
                                    } label: {
                                        HStack(alignment:.top,spacing:8) {
                                            Text(title).font(Robo.title(15)).foregroundStyle(Robo.textPrimary).frame(maxWidth:.infinity,alignment:.leading)
                                            Image(systemName:"chevron.down").font(.system(size:13,weight:.semibold)).foregroundStyle(Robo.textSecondary)
                                                .rotationEffect(.degrees(expanded ? 180 : 0)).accessibilityHidden(true)
                                        }.frame(minHeight:44).contentShape(Rectangle())
                                    }.buttonStyle(.plain).multilineTextAlignment(.leading)
                                        .accessibilityIdentifier("operation-item-\(operation.id)").accessibilityValue(expanded ? "Expanded" : "Collapsed")
                                } else {
                                    Text(title).font(Robo.title(15)).foregroundStyle(Robo.textPrimary)
                                }
                                Text("\(operation.status.uppercased()) · \(operation.retryCount) retries").font(Robo.mono()).foregroundStyle(Robo.amber)
                                Text(Date(timeIntervalSince1970:operation.timestamp / 1000).formatted()).font(Robo.mono()).foregroundStyle(Robo.textSecondary)
                                if let store = operation.payload["storeName"] { Text("Location: " + store).font(Robo.mono()).foregroundStyle(Robo.textSecondary) }
                                if let restriction = model.operationRestriction(operation) { Text(restriction).font(Robo.body(13)).foregroundStyle(Robo.amber) }
                                if let error = operation.error { Text(error).font(Robo.body(13)).foregroundStyle(Robo.textSecondary) }
                                if expanded, let beer {
                                    OperationBeerDetails(beer:beer,title:title).accessibilityIdentifier("operation-details-\(operation.id)")
                                }
                                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:12)) : AnyLayout(HStackLayout())) {
                                    Button("RETRY") { retry = operation }.buttonStyle(RoboButtonStyle()).disabled(model.offline || model.processing || model.operationRestriction(operation) != nil)
                                        .opacity(model.offline || model.processing || model.operationRestriction(operation) != nil ? 0.45 : 1)
                                        .accessibilityIdentifier("operation-retry-\(operation.id)")
                                    Button("REMOVE") { removal = operation }.buttonStyle(RoboButtonStyle(color:Robo.red)).disabled(model.processing || operation.status == "retrying")
                                        .accessibilityIdentifier("operation-remove-\(operation.id)")
                                }
                            }
                        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).contentCard()
                            .accessibilityElement(children:.contain).accessibilityIdentifier("operation-card-\(operation.id)")
                    }
                }.padding(18).frame(maxWidth:760).frame(maxWidth:.infinity)
            }.background(Robo.background).foregroundStyle(Robo.text).navigationTitle("Pending Operations").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("Close") { dismiss() } }
                    ToolbarItem(placement:.primaryAction) { Button("Clear All",role:.destructive) { confirmClear = true }.disabled(model.operations.isEmpty || model.processing) }
                }
                .confirmationDialog("Clear all saved operations?",isPresented:$confirmClear,titleVisibility:.visible) {
                    Button("Clear All",role:.destructive) { model.clearOperations() }
                } message: { Text("This removes saved requests from this device. Beers already submitted to your queue remain there.") }
                .confirmationDialog("Retry this operation?",isPresented:Binding(get:{ retry != nil },set:{ if !$0 { retry = nil } }),titleVisibility:.visible) {
                    if let operation = retry { Button("Retry") { Task { await model.retryOperation(operation.id) }; retry = nil } }
                } message: { Text("Check your beer queue first if the previous request could not be confirmed.") }
                .confirmationDialog("Remove saved operation?",isPresented:Binding(get:{ removal != nil },set:{ if !$0 { removal = nil } }),titleVisibility:.visible) {
                    if let operation = removal { Button("Remove",role:.destructive) { model.removeOperation(operation.id); removal = nil } }
                }
        }.tint(Robo.cyan).noticeAlert(.operations,model:model,blocked:confirmClear || retry != nil || removal != nil)
    }
}

/// The beer behind a saved check-in. Its name shows only when the saved title differs.
private struct OperationBeerDetails: View {
    let beer: Beer
    let title: String
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Divider().overlay(Robo.hairline)
            if beer.brew_name != title { Text(beer.brew_name).font(Robo.title(14)).foregroundStyle(Robo.textPrimary) }
            if !beer.brewer.isEmpty { Text(beer.brewer).font(Robo.body(13)).foregroundStyle(Robo.textSecondary) }
            BeerStyleLine(beer:beer,wraps:true)
            if let abv = beer.abv { Text("\(abv.formatted())% ABV").font(Robo.mono(10)).foregroundStyle(Robo.textSecondary) }
            BeerExpandedDetails(beer:beer,dateLabel:"Added")
            Button("UNTAPPD") { model.openUntappd(beer) }.buttonStyle(BeerControlStyle(appearance:.outline)).accessibilityIdentifier("untappd-\(beer.id)")
        }.accessibilityElement(children:.contain)
    }
}
