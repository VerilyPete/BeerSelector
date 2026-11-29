import SwiftUI

struct BeerListScreen: View {
    let kind: AppTab
    @EnvironmentObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) var reducedMotion
    @State private var filter = BeerFilter()
    /// A queued card and a list card never share a key, whatever their beer IDs.
    private enum OpenCard: Hashable { case queued(String), listed(String) }
    @State private var expandedID: OpenCard?
    @State private var search = ""
    /// The list (searched, filtered, sorted) and, on the Beerfinder, the queued group above it (searched and filtered, in queue order).
    private var sections: (list: [Beer], queued: [QueuedFinderBeer]) {
        switch kind {
        case .finder:
            let finder = model.finderBeers
            return (filter.apply(finder.toDiscover,tasted:false),finder.queued.filter { filter.matches($0.beer) })
        case .tasted: return (filter.apply(model.tastedBeers,tasted:true),[])
        default: return (filter.apply(model.allBeers,tasted:false),[])
        }
    }
    private var refreshing: Bool { model.refreshing || (kind == .finder && model.loadingQueue) }
    private var hasFilters: Bool { !filter.search.isEmpty || !search.isEmpty || filter.container != .all }
    private var refreshError: String? { model.error ?? (kind == .finder ? model.queueError : nil) }
    private func refreshList() async {
        if kind == .finder { await model.refreshFinder() } else { await model.refresh() }
    }
    private func countLabel(_ count: Int, queued: Int) -> String {
        let base = "\(count) \(kind == .finder ? "to discover" : kind == .tasted ? "tasted beers" : "beers on tap")"
        return queued > 0 ? base + " · \(queued) queued" : base
    }
    var body: some View {
        let (filtered,queued) = sections
        return GeometryReader { geometry in
            // Match the reference tablet breakpoints using available window width (including Split View).
            let columnCount = typeSize.isAccessibilitySize ? 1 : geometry.size.width >= 1024 ? 3 : geometry.size.width >= 768 ? 2 : 1
            let columns = Array(repeating:GridItem(.flexible(),spacing:8,alignment:.top),count:columnCount)
            VStack(spacing:12) {
                TitleRow(title:kind.title) { headerButtons }.tabHeader(kind)
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(Robo.steel)
                    TextField(kind == .tasted ? "Search tasted beer..." : kind == .finder ? "Search available beer..." : "Search beer...",text:$search).font(Robo.mono(12)).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("search-input")
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName:"xmark.circle.fill").frame(width:44,height:44) }.accessibilityLabel("Clear search") }
                }.padding(.horizontal,12).frame(minHeight:38).modifier(ChromeBezel(radius:12))
                Text(countLabel(filtered.count,queued:queued.count)).font(Robo.mono(10)).foregroundStyle(Robo.steel).frame(maxWidth:.infinity,alignment:.leading)
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:6) { containerSegments(vertical:false); sortControls(.full); Spacer(minLength:0) }.fixedSize(horizontal:true,vertical:false)
                    HStack(spacing:6) { containerSegments(vertical:false); sortControls(.short); Spacer(minLength:0) }.fixedSize(horizontal:true,vertical:false)
                    HStack(spacing:6) { containerSegments(vertical:false); sortControls(.icon); Spacer(minLength:0) }.fixedSize(horizontal:true,vertical:false)
                    VStack(alignment:.leading,spacing:0) {
                        HStack(spacing:4) { containerSegments(vertical:false) }.fixedSize(horizontal:true,vertical:false)
                        sortControls(.full).fixedSize(horizontal:true,vertical:false)
                    }
                    VStack(alignment:.leading,spacing:0) { containerSegments(vertical:true); sortControls(.full) }
                }.frame(maxWidth:.infinity,alignment:.leading)
                if kind == .finder, let queueError = model.queueError {
                    Text(queueError).font(Robo.mono()).foregroundStyle(Robo.red)
                        .frame(maxWidth:.infinity,alignment:.leading).accessibilityIdentifier("finder-queue-error")
                }
                ScrollView {
                    LazyVStack(spacing:8) {
                        if !queued.isEmpty {
                            VStack(alignment:.leading,spacing:8) {
                                Text("QUEUED").font(Robo.mono(10)).tracking(1.4).foregroundStyle(QueueChrome.secondary)
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(.top,4).accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns:columns,alignment:.leading,spacing:8) {
                                    ForEach(queued) { item in
                                        let key = OpenCard.queued(item.id)
                                        BeerCard(beer:item.beer,expanded:expandedID == key,dateLabel:"Added",checkIn:false,queuePosition:item.position,queueEntry:item.entry,delete:{ model.requestQueueDeletion($0) },toggle:{ withAnimation(reducedMotion ? nil : .easeInOut(duration:0.2)) { expandedID = expandedID == key ? nil : key } })
                                    }
                                }
                            }.accessibilityElement(children:.contain).accessibilityIdentifier("finder-queued-group")
                            if !filtered.isEmpty {
                                Text("TO DISCOVER").font(Robo.mono(10)).tracking(1.4).foregroundStyle(Robo.steel)
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(.top,8).accessibilityAddTraits(.isHeader)
                            }
                        }
                        if filtered.isEmpty && queued.isEmpty && refreshing {
                            ProgressView("Refreshing beers…").tint(Robo.cyan).font(Robo.mono())
                                .padding(.vertical,40).accessibilityIdentifier("beer-list-refreshing")
                        }
                        else if filtered.isEmpty && queued.isEmpty {
                            VStack(spacing:16) {
                                Image(systemName:"mug").font(.system(size:40)).foregroundStyle(Robo.cyan)
                                Text(hasFilters ? "No beers match your filters" : "No beers to display").font(Robo.title(18))
                                Text(refreshError != nil ? "Try refreshing again to update this list." : "Try another filter or refresh the list.").font(Robo.mono()).multilineTextAlignment(.center)
                                if hasFilters {
                                    Button("Clear Filters") { search = ""; filter.search = ""; filter.container = .all; expandedID = nil }
                                        .buttonStyle(RoboButtonStyle()).accessibilityIdentifier("clear-beer-filters")
                                }
                                Button(refreshError != nil ? "Try Again" : "Refresh") { Task { await refreshList() } }
                                    .buttonStyle(RoboButtonStyle()).accessibilityIdentifier("retry-beer-refresh")
                            }.padding(.vertical,40)
                        }
                        LazyVGrid(columns:columns,alignment:.leading,spacing:8) {
                            ForEach(filtered) { beer in
                                BeerCard(beer:beer,expanded:expandedID == .listed(beer.id),dateLabel:kind == .tasted ? "Tasted" : "Added",checkIn:kind == .finder,toggle:{ withAnimation(reducedMotion ? nil : .easeInOut(duration:0.2)) { expandedID = expandedID == .listed(beer.id) ? nil : .listed(beer.id) } })
                            }
                        }
                    }.padding(.bottom,20)
                        .animation(reducedMotion ? nil : .easeInOut(duration:0.25),value:queued.map(\.id))
                }.scrollBounceBehavior(.always).refreshable { await refreshList() }
            }.padding(.horizontal,18).padding(.top,8)
        }
            // Only the Beerfinder presents it; All Beers and Tasted stay mounted alongside.
            .alert("Delete queued beer?",isPresented:Binding(get:{ kind == .finder && model.queuedDeletion != nil },set:{ if !$0 { model.cancelQueueDeletion() } })) {
                Button("Delete",role:.destructive) { Task { await model.confirmQueueDeletion() } }
                Button("Cancel",role:.cancel) { model.cancelQueueDeletion() }
            } message: { Text(model.queuedDeletion?.name ?? "") }
            .task(id:search) { do { try await Task.sleep(for:.milliseconds(300)); filter.search = search; expandedID = nil } catch {} }
            .task {
                #if DEBUG
                if model.previewMode, ProcessInfo.processInfo.arguments.contains("--preview-expanded") {
                    try? await Task.sleep(for:.milliseconds(400))
                    expandedID = sections.list.first.map { .listed($0.id) }
                }
                #endif
            }
    }
    private func containerSegments(vertical: Bool) -> some View {
        (vertical ? AnyLayout(VStackLayout(alignment:.leading,spacing:0)) : AnyLayout(HStackLayout(spacing:4))) {
            ForEach(ContainerFilter.allCases,id:\.self) { option in
                let selected = filter.container == option
                Button(option.segmentTitle) {
                    UIImpactFeedbackGenerator(style:.light).impactOccurred()
                    filter.container = option; expandedID = nil
                }.buttonStyle(BeerControlStyle(appearance:selected ? .selected : .chrome))
                    .accessibilityIdentifier("container-filter-\(option.segmentID)")
                    .accessibilityLabel(option.spokenTitle)
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.accessibilityElement(children:.contain).accessibilityLabel("Container filter")
    }
    private enum ChipWidth { case full, short, icon }
    private func sortControls(_ width: ChipWidth) -> some View {
        let current = SortOption(filter:filter)
        return Menu {
            Picker("Sort",selection:Binding(get:{ SortOption(filter:filter) },set:{ option in
                UIImpactFeedbackGenerator(style:.light).impactOccurred(); option.apply(to:&filter)
            })) {
                ForEach(SortOption.all,id:\.chipLabel) { option in
                    Label { Text(option.menuTitle) } icon: { SortGlyph.menuImage(option) }.tag(option)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing:6) {
                SortGlyph(option:current)
                switch width {
                case .full: Text(current.chipLabel)
                case .short: Text(current.shortChipLabel)
                case .icon: EmptyView()
                }
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
            }
        }.menuStyle(.button).buttonStyle(BeerControlStyle())
            .accessibilityIdentifier("sort-menu").accessibilityLabel("Sort: \(current.spokenLabel)")
    }
    @ViewBuilder private var headerButtons: some View {
        if refreshing { ProgressView().tint(Robo.cyan).frame(width:44,height:44).accessibilityLabel("Refreshing beers") }
        HeaderActions()
    }
}
/// C1: a screen title with its header buttons on one line, or the buttons below the title when one line doesn't fit.
struct TitleRow<Buttons: View>: View {
    let title: String
    @ViewBuilder let buttons: Buttons
    var body: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:0) { DisplayTitle(title:title).fixedSize(); Spacer(minLength:4); buttons }
            VStack(alignment:.leading,spacing:8) { DisplayTitle(title:title); HStack(spacing:0) { buttons } }
        }
    }
}
extension View {
    /// Names a tab's header (header-home, header-beers, …) so UI tests can tell its buttons from a hidden tab's.
    func tabHeader(_ tab: AppTab) -> some View { accessibilityElement(children:.contain).accessibilityIdentifier("header-\(tab.rawValue.lowercased())") }
}
/// The header buttons every tab shares: Queue and Rewards for UFO Club members, then Settings.
struct HeaderActions: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.isMember {
            Button { model.showQueue = true } label: {
                Group {
                    if model.loadingQueue { ProgressView().tint(Robo.amber).frame(width:32,height:32).modifier(AmberWell()) }
                    else { AmberIcon(symbol:"list.bullet.rectangle") }
                }.frame(width:44,height:44).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(model.loadingQueue)
                .accessibilityIdentifier("view-queue-button").accessibilityLabel("View beer queue").accessibilityValue(model.loadingQueue ? "Loading" : "")
            Button { model.showRewards = true } label: { AmberIcon(symbol:"gift").frame(width:44,height:44).contentShape(Rectangle()) }.buttonStyle(.plain)
                .accessibilityIdentifier("finder-rewards-button").accessibilityLabel("View rewards")
        }
        Button { model.showSettings = true } label: { IconWell(symbol:"gearshape").frame(width:44,height:44) }.buttonStyle(.plain)
            .accessibilityLabel("Open settings").accessibilityIdentifier("settings-nav-button")
    }
}
/// The amber chrome well for the Queue and Rewards buttons.
struct AmberWell: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(ChromeBezel(radius:10,rim:2,gradient:Robo.amberChrome,well:Robo.color(0x1A1200),edge:Robo.color(0xFFE082).opacity(0.18)))
    }
}
struct AmberIcon: View {
    let symbol: String
    var body: some View {
        Image(systemName:symbol).font(.system(size:17)).foregroundStyle(Robo.color(0xD4AB50))
            .frame(width:32,height:32).modifier(AmberWell()).accessibilityHidden(true)
    }
}
/// The sort chip's icon: the BeerIcons glyph for ABV, an SF Symbol otherwise.
private struct SortGlyph: View {
    let option: SortOption
    var body: some View {
        if option.usesBeerIcon { Text("\u{f003}").font(.custom(Robo.beerIconFont,size:14)) }
        else { Image(systemName:SortGlyph.symbol(option)).font(.system(size:12)) }
    }
    static func symbol(_ option: SortOption) -> String { option.sort == .date ? "calendar" : "textformat" }
    /// Menus draw only images, so the BeerIcons glyph is rendered to one.
    @MainActor static func menuImage(_ option: SortOption) -> Image {
        guard option.usesBeerIcon, let font = UIFont(name:Robo.beerIconFont,size:20) else { return Image(systemName:symbol(option)) }
        let glyph = NSAttributedString(string:"\u{f003}",attributes:[.font:font,.foregroundColor:UIColor.label])
        let image = UIGraphicsImageRenderer(size:glyph.size()).image { _ in glyph.draw(at:.zero) }
        return Image(uiImage:image.withRenderingMode(.alwaysTemplate))
    }
}
private extension ContainerFilter {
    var segmentTitle: String { self == .cans ? "CANS & BOTTLES" : rawValue }
    var spokenTitle: String { switch self { case .all: "All"; case .draft: "Draft"; case .cans: "Cans and bottles" } }
    var segmentID: String { switch self { case .all: "all"; case .draft: "draft"; case .cans: "cans" } }
}
struct BeerCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let beer: Beer
    let expanded: Bool
    let dateLabel: String
    let checkIn: Bool
    var large = false
    /// Beerfinder's queued group: the row's queue position, or NEW before Saucer lists it.
    var queuePosition: String? = nil
    /// Beerfinder's queued group: the row the card can delete, and where to ask for confirmation.
    var queueEntry: QueueEntry? = nil
    var delete: ((QueueEntry) -> Void)? = nil
    let toggle: () -> Void
    @EnvironmentObject var model: AppModel
    private var pending: Bool { model.hasSavedCheckIn(beer.id) }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.top,spacing:6) {
                Button(action:toggle) {
                    (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:10)) : AnyLayout(HStackLayout(spacing:10))) {
                        if let queuePosition {
                            Text(queuePosition).font(Robo.mono(queuePosition.count > 2 ? 9 : 11)).foregroundStyle(QueueChrome.secondary)
                                .fixedSize().padding(.horizontal,4).frame(minWidth:32,minHeight:32)
                                .background(QueueChrome.background,in:RoundedRectangle(cornerRadius:10))
                                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(QueueChrome.metal.opacity(0.4),lineWidth:1))
                                .accessibilityLabel(Int(queuePosition).map { "Queue position \($0)" } ?? "Just queued")
                        }
                        BeerIconWell(glyph:glyph).accessibilityLabel(beer.container_type ?? "Unknown container")
                        VStack(alignment:.leading,spacing:3) {
                            Text(beer.brew_name).font(Robo.title(large ? 18 : 15)).foregroundStyle(Robo.textPrimary).lineLimit(expanded || typeSize.isAccessibilitySize ? nil : 1).accessibilityIdentifier("\(queuePosition == nil ? "" : "queued-")beer-name-\(beer.id)")
                            Group {
                                if let arrival {
                                    ViewThatFits(in:.horizontal) {
                                        Text("\(beer.brewer) · \(arrival)").lineLimit(1)
                                        VStack(alignment:.leading,spacing:3) { Text(beer.brewer).lineLimit(textLines); Text(arrival).lineLimit(textLines) }
                                    }
                                } else {
                                    Text(brewerLine).lineLimit(textLines)
                                }
                            }.font(Robo.body(large ? 15 : 13)).foregroundStyle(Robo.textSecondary)
                            BeerStyleLine(beer:beer,size:large ? 13 : 10)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        if let abv = beer.abv { Text("\(abv.formatted())%").font(Robo.mono(large ? 14 : 11).weight(.bold)).foregroundStyle(Robo.textPrimary).padding(.horizontal,8).padding(.vertical,4).frame(minHeight:28).overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color.white.opacity(0.2),lineWidth:1)) }
                    }.frame(minHeight:46).contentShape(Rectangle())
                }.buttonStyle(.plain).multilineTextAlignment(.leading).accessibilityIdentifier("\(queuePosition == nil ? "" : "queued-")beer-item-\(beer.id)").accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if let queueEntry, let delete {
                    QueueDeleteButton(name:queueEntry.name,busy:model.busyIDs.contains(queueEntry.id)) { delete(queueEntry) }
                        .accessibilityIdentifier("queued-delete-\(queueEntry.id)")
                }
            }
                if expanded {
                    Divider().overlay(Robo.hairline)
                    BeerExpandedDetails(beer:beer,dateLabel:beer.tasted_date.isEmpty ? dateLabel : nil)
                    if dateLabel == "Tasted", model.isMember { BeerFeedbackControls(beer:beer) }
                    HStack {
                        if checkIn {
                            Button { if pending { model.showOperations = true } else { Task { await model.checkIn(beer) } } } label: { if model.busyIDs.contains(beer.id) { ProgressView().tint(Robo.amber) } else { Text(pending ? "REVIEW REQUEST" : "CHECK IN") } }.buttonStyle(BeerControlStyle(appearance:.amber)).disabled(model.busyIDs.contains(beer.id)).accessibilityIdentifier("check-in-\(beer.id)").accessibilityLabel(pending ? "Review saved request for \(beer.brew_name)" : "Check in \(beer.brew_name)").accessibilityValue(pending ? "Saved request" : model.busyIDs.contains(beer.id) ? "Submitting" : "")
                        }
                        if dateLabel != "Tasted" { Button("UNTAPPD") { model.openUntappd(beer) }.buttonStyle(BeerControlStyle(appearance:checkIn ? .amber : .outline)).accessibilityIdentifier("untappd-\(beer.id)") }
                    }
                }
        }.padding(12).contentCard()
    }
    private var brewerLine: String {
        beer.tasted_date.isEmpty ? beer.brewer : "\(beer.brewer) · \(dateLabel) \(beer.displayDate)"
    }
    private var textLines: Int? { expanded || typeSize.isAccessibilitySize ? nil : 1 }
    private var arrival: String? { large && beer.tasted_date.isEmpty ? beer.arrivalLabel() : nil }
    private var glyph: String { ["tulip":"\u{f000}","pint":"\u{f001}","can":"\u{f002}","bottle":"\u{f003}","flight":"\u{f004}"][beer.container_type ?? ""] ?? "?" }
}

/// Style and container, as every beer summary shows them.
struct BeerStyleLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let beer: Beer
    var size: CGFloat = 10
    var container = true
    /// Opened details wrap; a card's header stays on one line.
    var wraps = false
    var body: some View {
        Text([beer.brew_style,container ? beer.brew_container : ""].filter { !$0.isEmpty }.joined(separator:" · "))
            .font(Robo.mono(size)).foregroundStyle(Robo.textSecondary).lineLimit(wraps || typeSize.isAccessibilitySize ? nil : 1)
    }
}
/// The date line and description a beer card reveals when it opens.
struct BeerExpandedDetails: View {
    let beer: Beer
    /// Nil leaves the date line out.
    let dateLabel: String?
    /// Shown in place of an empty description; nil shows nothing.
    var emptyDescription: String? = nil
    var body: some View {
        if let dateLabel { Text("\(dateLabel): \(dateLabel == "Added" ? beer.addedDisplayDate : beer.displayDate)").font(Robo.mono(10)).foregroundStyle(Robo.textSecondary) }
        if let description = beer.visibleDescription {
            Text("Description").font(Robo.title(13)).foregroundStyle(Robo.textPrimary)
            Text(description).font(Robo.body(14)).foregroundStyle(Robo.textSecondary).lineSpacing(4).accessibilityIdentifier("beer-description-\(beer.id)")
        } else if let emptyDescription {
            Text(emptyDescription).font(Robo.body(14)).foregroundStyle(Robo.textSecondary).accessibilityIdentifier("beer-description-\(beer.id)")
        }
    }
}

struct BeerFeedbackControls: View {
    let beer: Beer
    @EnvironmentObject var model: AppModel
    var body: some View {
        let account = model.recommendationAccount
        let rating = model.beerFeedback.first { $0.id == beer.id }?.rating
        ViewThatFits(in:.horizontal) {
            HStack { buttons(rating:rating,account:account) }
            VStack(alignment:.leading) { buttons(rating:rating,account:account) }
        }
    }
    @ViewBuilder private func buttons(rating: BeerRating?, account: String?) -> some View {
        ForEach(BeerRating.allCases,id:\.self) { choice in
            Button { model.setBeerRating(beer,rating:choice,account:account) } label: {
                Label(choice.label,systemImage:choice == .liked ? "hand.thumbsup" : "hand.thumbsdown")
            }.buttonStyle(BeerControlStyle(appearance:rating == choice ? .selected : .outline))
                .accessibilityIdentifier("beer-feedback-\(beer.id)-\(choice.rawValue)")
                .accessibilityAddTraits(rating == choice ? .isSelected : [])
        }
    }
}
