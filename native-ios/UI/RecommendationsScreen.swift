import SwiftUI

@MainActor
struct RecommendationsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: AppModel
    @ObservedObject private var controller: RecommendationController
    @ObservedObject private var modes: SuggestionModeState
    @State private var selected: Set<String> = []
    @State private var expanded: Set<String> = []
    @State private var confirming = false
    init(model: AppModel) {
        self.model = model
        self.controller = model.recommendations
        self.modes = model.suggestionMode
    }
    private var shownMode: SuggestionMode { controller.displayedMode(current:modes.mode) }
    private var intro: String {
        if !controller.suggestions.isEmpty || busy {
            return controller.historyCount == 0 ? "A few options from your location’s taplist to help you choose." :
                "A few options from your taplist, using \(controller.historyCount) recent tastings to help narrow the list."
        }
        return shownMode == .appleIntelligence
            ? "A shortcut to a few options. Choose your preferences or describe what sounds good, then tap Find suggestions."
            : "A shortcut to a few options from your taplist. Choose your preferences and styles, then tap Find local matches."
    }
    private var busy: Bool { controller.generating || controller.submitting }
    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    VStack(alignment:.leading,spacing:8) {
                        LabelPlate(title:shownMode.plate,cyan:true) // Provenance must stay legible: dark text on cyan.
                            .accessibilityElement(children:.combine)
                            .accessibilityIdentifier("suggestion-mode-plate")
                        Text("Narrow down the taplist").font(Robo.title(25)).foregroundStyle(QueueChrome.text)
                        Text(intro)
                            .font(Robo.body(14)).foregroundStyle(QueueChrome.secondary)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    SuggestionModeStatus(modes:modes)
                    SuggestionPreferenceControls(preferences:Binding(get:{controller.preferences},set:{controller.setPreferences($0)}),
                                                 mode:shownMode,
                                                 hasSavedMatches:controller.hasSavedMatches(for:controller.preferences))
                        .disabled(controller.submitting)
                    if let message = controller.message {
                        Text(message).font(Robo.body(14)).foregroundStyle(Robo.amber)
                            .accessibilityIdentifier("recommendation-message")
                    }
                    if busy {
                        HStack(spacing:10) {
                            ProgressView().tint(QueueChrome.cyan)
                            Text(controller.submitting ? "Checking availability and adding your selections…" : "Finding a few options for you…")
                                .font(Robo.body(14)).foregroundStyle(QueueChrome.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,12)
                    }
                    if controller.fallback != nil, !controller.suggestions.isEmpty, !busy {
                        fallbackNotice.id("fallback-notice")
                    }
                    if !controller.suggestions.isEmpty, !busy {
                        resultsHeader.id("results")
                    }
                    ForEach(controller.suggestions) { suggestion in
                        card(suggestion)
                    }
                    if !controller.suggestions.isEmpty {
                        Text(SuggestionMode.resultSource(mode:shownMode,usedModel:controller.usedModel,
                                                         retrieval:controller.retrievalSource))
                            .font(Robo.body(12)).foregroundStyle(QueueChrome.secondary)
                            .accessibilityIdentifier("recommendation-source")
                        if shownMode != modes.mode, modes.mode != .off {
                            Text("Your next search uses \(modes.mode == .localMatching ? "local matching" : "Apple Intelligence").")
                                .font(Robo.body(12)).foregroundStyle(Robo.amber)
                                .accessibilityIdentifier("recommendation-next-mode")
                        }

                    }
                    Button {
                        selected = []; Task { await controller.generate() }
                    } label: {
                        if controller.generating {
                            HStack(spacing:10) { ProgressView().tint(QueueChrome.cyan); Text("Finding suggestions…") }
                        } else {
                            Text(controller.suggestions.isEmpty ? (modes.mode == .localMatching ? "Find local matches" : "Find suggestions") : "Show another selection")
                        }
                    }.buttonStyle(BeerControlStyle()).disabled(busy || (model.offline && !model.previewMode))
                        .accessibilityIdentifier("recommendation-generate")
                    Text("Recent history stays on this device and survives a new UFO round. Clear it in Settings. Signing out removes it.")
                        .font(Robo.body(12)).foregroundStyle(QueueChrome.secondary)
                }.padding(18).frame(maxWidth:760).frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
                .onChange(of:controller.suggestions) { _,suggestions in
                    guard !suggestions.isEmpty else { return }
                    withAnimation { scroller.scrollTo(controller.fallback == nil ? "results" : "fallback-notice",anchor:.top) }
                    AccessibilityNotification.Announcement(Self.resultsAnnouncement(count:suggestions.count,fellBack:controller.fallback != nil)).post()
                }
                .sensoryFeedback(.success,trigger:controller.suggestions) { _,new in !new.isEmpty }
                .onChange(of:controller.fallback) { _,fallback in
                    guard fallback != nil else { return }
                    withAnimation { scroller.scrollTo("fallback-notice",anchor:.top) }
                }
                .background(Robo.background).foregroundStyle(QueueChrome.text)
                .safeAreaInset(edge:.bottom) {
                    if !controller.suggestions.isEmpty {
                        VStack(spacing:8) {
                            Text("Choose one or more beers").font(Robo.body(13)).foregroundStyle(QueueChrome.secondary)
                            Button("Add \(selected.count) to queue") { confirming = true }
                                .buttonStyle(BeerControlStyle(appearance:.amber))
                                .disabled(selected.isEmpty || busy || (model.offline && !model.previewMode))
                                .accessibilityIdentifier("recommendation-add-selected")
                        }.frame(maxWidth:.infinity).padding(14).background(Robo.background)
                    }
                }
                .navigationTitle("Suggestions").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Done") { dismiss() }.disabled(controller.submitting) } }
                .confirmationDialog("Add these beers to your queue?",isPresented:$confirming,titleVisibility:.visible) {
                    Button("Add \(selected.count) to queue") {
                        let ids = selected
                        selected = []
                        Task { await controller.submit(ids:ids) }
                    }
                    Button("Cancel",role:.cancel) {}
                } message: {
                    Text(controller.suggestions.filter { selected.contains($0.id) }.map { $0.beer.brew_name }.joined(separator:"\n"))
                }
                .onChange(of:model.recommendationSnapshot) { _,_ in controller.invalidateIfChanged() }
                .onChange(of:controller.suggestions) { _,_ in selected = []; expanded = [] }
                .onDisappear { controller.cancel() }
                .onAppear { controller.conformRequestToMode(); controller.prepare() }
                .onChange(of:modes.mode) { _,_ in controller.conformRequestToMode(); controller.prepare() }
                .onChange(of:controller.suggestions.isEmpty) { _,_ in controller.conformRequestToMode() }
                .interactiveDismissDisabled(controller.submitting)
            }
        }.tint(QueueChrome.cyan).noticeAlert(.recommendations,model:model,blocked:confirming)
    }
    static func resultsTitle(_ count: Int) -> String { count == 1 ? "1 suggestion" : "\(count) suggestions" }
    /// VoiceOver doesn't follow the scroll to the fallback notice, so the announcement carries it.
    static func resultsAnnouncement(count: Int, fellBack: Bool) -> String {
        fellBack ? "Apple Intelligence couldn’t answer this time. \(count == 1 ? "1 local match" : "\(count) local matches") ready"
            : resultsTitle(count) + " ready"
    }
    private var resultsHeader: some View {
        Text(Self.resultsTitle(controller.suggestions.count)).font(Robo.title(20)).foregroundStyle(QueueChrome.text)
            .padding(.top,4)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("recommendation-results")
    }
    /// A fallback from Apple Intelligence is never left to the footnote.
    private var fallbackNotice: some View {
        VStack(alignment:.leading,spacing:12) {
            Label("Apple Intelligence couldn’t answer this time. These are local matches from your tasting history.",
                  systemImage:"exclamationmark.triangle")
                .font(Robo.title(14)).foregroundStyle(Robo.amber)
                .fixedSize(horizontal:false,vertical:true)
            if controller.canRetryAppleIntelligence(current:modes.mode) {
                Button("Try Apple Intelligence again") {
                    selected = []; Task { await controller.generate() }
                }.buttonStyle(BeerControlStyle()).disabled(busy || (model.offline && !model.previewMode))
                    .accessibilityIdentifier("recommendation-fallback-retry")
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Robo.display,in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Robo.amber.opacity(0.7),lineWidth:1))
            .accessibilityElement(children:.contain)
            .accessibilityIdentifier("recommendation-fallback-notice")
    }
    private func card(_ suggestion: BeerSuggestion) -> some View {
        let beer = suggestion.beer
        let chosen = selected.contains(beer.id)
        let outcome = controller.outcomes[beer.id]
        return VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.top,spacing:12) {
                Image(systemName:"mug").font(.system(size:20)).foregroundStyle(Robo.textSecondary)
                    .frame(width:36,height:36).background(Robo.background,in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.white.opacity(0.2),lineWidth:1))
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:5) {
                    Text(beer.brew_name).font(Robo.title(17)).foregroundStyle(QueueChrome.text)
                        .accessibilityIdentifier("recommendation-card-\(beer.id)")
                        .fixedSize(horizontal:false,vertical:true)
                    Text([beer.brewer,beer.brew_style,beer.brew_container].filter { !$0.isEmpty }.joined(separator:" · "))
                        .font(Robo.mono(11)).foregroundStyle(QueueChrome.secondary).fixedSize(horizontal:false,vertical:true)
                    if let abv = beer.abv {
                        Text("\(abv.formatted())% ABV").font(Robo.mono(11)).foregroundStyle(QueueChrome.secondary)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Text(suggestion.reason).font(Robo.body(14)).foregroundStyle(QueueChrome.secondary)
                .fixedSize(horizontal:false,vertical:true)
            if expanded.contains(beer.id) {
                VStack(alignment:.leading,spacing:8) {
                    BeerExpandedDetails(beer:beer,dateLabel:"Added",emptyDescription:"No description available.")
                }.fixedSize(horizontal:false,vertical:true)
                    .accessibilityElement(children:.contain).accessibilityIdentifier("recommendation-expanded-\(beer.id)")
            }
            if let outcome {
                Text(outcome.rawValue).font(Robo.mono(12)).foregroundStyle(outcome == .added ? QueueChrome.cyan : Robo.amber)
                    .accessibilityIdentifier("recommendation-result-\(beer.id)")
            }
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) { selectionButton(suggestion,chosen:chosen,disabled:outcome != nil); detailsButton(beer) }
                VStack(alignment:.leading,spacing:12) { selectionButton(suggestion,chosen:chosen,disabled:outcome != nil); detailsButton(beer) }
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .contentCard()
            .overlay { if chosen { RoundedRectangle(cornerRadius:14).strokeBorder(QueueChrome.cyan,lineWidth:1) } }

    }
    private func selectionButton(_ suggestion: BeerSuggestion,chosen: Bool,disabled: Bool) -> some View {
        Button {
            if chosen { selected.remove(suggestion.id) } else { selected.insert(suggestion.id) }
            controller.recordSelection(id:suggestion.id,selected:!chosen)
        } label: {
            Label(chosen ? "Selected" : "Select",systemImage:chosen ? "checkmark.circle.fill" : "circle")
        }.buttonStyle(BeerControlStyle()).disabled(busy || disabled)
            .accessibilityLabel("Select \(suggestion.beer.brew_name)").accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("recommendation-select-\(suggestion.id)")
    }
    private func detailsButton(_ beer: Beer) -> some View {
        Button(expanded.contains(beer.id) ? "Hide details" : "Details") {
            if expanded.contains(beer.id) { expanded.remove(beer.id) } else { expanded.insert(beer.id) }
        }.buttonStyle(BeerControlStyle()).accessibilityLabel("Details for \(beer.brew_name)").accessibilityValue(expanded.contains(beer.id) ? "Expanded" : "Collapsed").accessibilityIdentifier("recommendation-details-\(beer.id)")
    }
}

private struct SuggestionPreferenceControls: View {
    @Binding var preferences: SuggestionPreferences
    let mode: SuggestionMode
    let hasSavedMatches: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("YOUR PREFERENCES").font(Robo.mono(10)).tracking(1.5).foregroundStyle(QueueChrome.secondary)
            Picker("Container",selection:$preferences.container) {
                ForEach(SuggestionContainer.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).accessibilityIdentifier("suggestion-container")
            Picker("ABV",selection:$preferences.abv) {
                ForEach(SuggestionABV.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("suggestion-abv")
            if mode == .localMatching {
                StyleChipPicker(preferences:$preferences,hasSavedMatches:hasSavedMatches)
            } else {
                SuggestionRequestField(preferences:$preferences)
            }
            Text("Lower and higher compare known ABVs among matching beers. Unknown ABVs are omitted unless you choose Any.")
                .font(Robo.body(12)).foregroundStyle(QueueChrome.secondary)
                .fixedSize(horizontal:false,vertical:true)
        }.padding(14).contentCard()
            .tint(QueueChrome.cyan)
    }
}

// A nominal view keeps the Settings-era generic metadata failure pattern out
// of the preference card as its controls grow.
private struct SuggestionRequestField: View {
    @FocusState private var editing: Bool
    @Binding var preferences: SuggestionPreferences
    private let examples = ["IPA", "Stout", "Crisp and refreshing", "Malty and smooth", "Something adventurous"]
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Style or mood (optional)").font(Robo.body(14)).foregroundStyle(QueueChrome.text)
            TextField("IPA, dry stout, crisp and refreshing…",text:$preferences.request)
                .font(Robo.mono(13)).padding(10)
                .background(Robo.background,in:RoundedRectangle(cornerRadius:8))
                .autocorrectionDisabled().submitLabel(.done).focused($editing)
                .onSubmit { editing = false }
                .accessibilityLabel("Style or mood")
                .accessibilityIdentifier("suggestion-request")
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(examples,id:\.self) { example in
                        Button(example) { editing = false; preferences.request = example }
                            .font(Robo.mono(11)).padding(.horizontal,10).padding(.vertical,8)
                            .background(Robo.background,in:Capsule()).buttonStyle(.plain)
                    }
                }
            }
            if !preferences.request.isEmpty {
                Text(preferences.styleRequest.summary)
                    .font(Robo.mono(10)).foregroundStyle(QueueChrome.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("suggestion-request-interpretation")
                Button("Clear style or mood") { editing = false; preferences.request = "" }
                    .font(Robo.mono(11))
            }
            Text("Use your own words, like ‘crisp and refreshing.’ Style names filter the taplist; when available, Apple Intelligence helps interpret other requests. Up to 160 characters.")
                .font(Robo.body(12)).foregroundStyle(QueueChrome.secondary)
                .fixedSize(horizontal:false,vertical:true)
        }
    }
}


/// Recheck while visible and on foregrounding: a model download or Settings
/// change can alter availability without restarting the app. No inference runs.
@MainActor
struct SuggestionModeStatus: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var modes: SuggestionModeState
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Label(modes.mode.statusTitle,systemImage:modes.mode.symbol)
                .font(Robo.title(13)).foregroundStyle(QueueChrome.text)
            Text(modes.compatibility.detail)
                .font(Robo.body(13)).foregroundStyle(QueueChrome.secondary)
                .fixedSize(horizontal:false,vertical:true)
        }
        .accessibilityElement(children:.combine)
        .accessibilityIdentifier("suggestion-compatibility")
        .task(id:scenePhase) { await modes.monitor(active:scenePhase == .active) }
    }
}

/// Local matching input: tri-state style chips, never free text. Each state is
/// shown by an icon and a color together, and spoken as a value.
private struct StyleChipPicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var preferences: SuggestionPreferences
    let hasSavedMatches: Bool
    private var chips: StyleChips { StyleChips(request:preferences.request) ?? StyleChips() }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Styles (optional)").font(Robo.body(14)).foregroundStyle(QueueChrome.text)
            Text("Tap a style to include it, again to exclude it, and again to clear it. Included styles mean any of these.")
                .font(Robo.body(12)).foregroundStyle(QueueChrome.secondary)
                .fixedSize(horizontal:false,vertical:true)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:typeSize.isAccessibilitySize ? 220 : 104),spacing:8)],
                      alignment:.leading,spacing:8) {
                ForEach(StyleChips.labels,id:\.self) { label in chip(label) }
            }
            if !hasSavedMatches {
                Text("Nothing on your saved taplist matches these choices. Try including another style or removing an exclusion, or find matches to refresh the taplist.")
                    .font(Robo.body(12)).foregroundStyle(Robo.amber)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("style-chips-no-match")
            }
            if chips != StyleChips() {
                Button("Clear styles") { preferences.request = "" }
                    .font(Robo.mono(11)).frame(minHeight:44)
                    .accessibilityIdentifier("style-chips-clear")
            }
        }
    }
    private func chip(_ label: String) -> some View {
        let state = chips.state(of:label)
        return Button {
            var next = chips
            next.cycle(label)
            preferences.request = next.request
        } label: {
            HStack(spacing:6) {
                switch state {
                case .off: EmptyView()
                case .include: Image(systemName:"checkmark")
                case .exclude: Image(systemName:"nosign")
                }
                Text(label).fixedSize(horizontal:false,vertical:true)
            }
            .font(Robo.mono(12)).padding(.horizontal,12).padding(.vertical,8)
            .frame(maxWidth:.infinity,minHeight:44)
            .foregroundStyle(state == .include ? Robo.background : QueueChrome.text)
            .background(state == .include ? QueueChrome.cyan : state == .exclude ? Robo.red.opacity(0.22) : Color.clear,in:Capsule())
            .overlay(Capsule().strokeBorder(state == .include ? QueueChrome.cyan : state == .exclude ? Robo.red.opacity(0.7) : QueueChrome.secondary.opacity(0.6),lineWidth:1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(chips.spokenValue(of:label))
        .accessibilityHint("Tap to cycle between not selected, included and excluded.")
        .accessibilityIdentifier("style-chip-\(label)")
    }
}
