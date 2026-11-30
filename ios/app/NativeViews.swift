import SwiftUI

@MainActor
struct TubeRoot: View {
    @ObservedObject var model: TubeModel
    @ObservedObject var google: GoogleAccount
    @Environment(\.openURL) private var openURL
    @State private var showingAccount = false
    @State private var showingTopics = false
    @State private var showingPlayerOptions = false

    var body: some View {
        Group {
            if let state = model.state {
                ZStack {
                    if state.fullscreen, let video = state.watch {
                        PlayerPanel(model: model, transport: model.transport, state: state, video: video, fullscreen: true)
                            .ignoresSafeArea()
                    } else {
                        switch state.onboard {
                        case "language", "welcome":
                            onboarding(state)
                        case "people":
                            feature("people")
                        default:
                            tabs(state)
                        }
                    }
                    KotlinView { model.core.overlays() }
                        .ignoresSafeArea()
                        .allowsHitTesting(state.overlay)
                        .accessibilityHidden(!state.overlay)
                }
                .preferredColorScheme(state.darkScheme)
                .statusBarHidden(state.fullscreen)
                .persistentSystemOverlays(state.fullscreen ? .hidden : .automatic)
                .onChange(of: state.fullscreen) { _, isFull in
                    if isFull { showingPlayerOptions = false }
                    rotate(toFullscreen: isFull)
                }
                .alert(model.text("TubeHaus"), isPresented: Binding(
                    get: { model.state?.reminder != nil },
                    set: { if !$0 { model.core.clearReminder() } }
                )) {
                    Button(model.text("OK")) { model.core.clearReminder() }
                } message: { Text(state.reminder ?? "") }
                .alert(model.text("Update available"), isPresented: Binding(
                    get: { model.state?.update != nil && state.onboard.isEmpty },
                    set: { if !$0 { model.core.clearUpdate() } }
                )) {
                    if let page = state.update.flatMap(URL.init(string:)) {
                        Button(model.text("Open GitHub")) { openURL(page); model.core.clearUpdate() }
                    }
                    Button(model.text("Later"), role: .cancel) { model.core.clearUpdate() }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .tint(Color.accentColor)
        .task { await google.restore() }
        .sheet(isPresented: $showingAccount) {
            GoogleAccountView(account: google, german: model.state?.lang == "de")
        }
        .sheet(isPresented: $showingTopics) {
            TopicSelection(model: model)
        }
        .sheet(isPresented: $showingPlayerOptions) {
            NavigationStack {
                feature("watch")
                    .navigationTitle(model.text("Video"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { closeButton { showingPlayerOptions = false } } }
            }
            .onChange(of: model.state?.screen) { _, screen in
                if screen != "watch" { showingPlayerOptions = false }
            }
        }
    }

    private func closeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "xmark") }.accessibilityLabel(model.text("Close"))
    }

    private func tabs(_ state: TubeState) -> some View {
        let active = selectedTab(state)
        return TabView(selection: Binding(get: { active }, set: { model.go($0) })) {
            if !state.homeOff && !state.kids {
                Tab(model.text("Home"), systemImage: "house", value: "home") { tabPage("home", state: state) }
            }
            if state.showShorts && !state.kids {
                Tab(model.text("Shorts"), systemImage: "play.rectangle.on.rectangle", value: "shorts") { tabPage("shorts", state: state) }
            }
            Tab(model.text("Subscriptions"), systemImage: "rectangle.stack", value: "subscriptions") { tabPage("subscriptions", state: state) }
            Tab(model.text("Library"), systemImage: "books.vertical", value: "library") { tabPage("library", state: state) }
            Tab(value: "search", role: .search) { tabPage("search", state: state) }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
    }

    private func selectedTab(_ state: TubeState) -> String {
        if state.screen == "search" { return "search" }
        if state.root == "home" && (state.homeOff || state.kids) { return "subscriptions" }
        if state.root == "shorts" && (!state.showShorts || state.kids) { return "subscriptions" }
        if state.root == "topic" && !state.homeOff && !state.kids { return "home" }
        return ["home", "shorts", "subscriptions", "library"].contains(state.root) ? state.root : "library"
    }

    @ViewBuilder
    private func tabPage(_ key: String, state: TubeState) -> some View {
        if selectedTab(state) == key {
            NavigationStack {
                page(state)
                    .navigationTitle(title(state))
                    .navigationBarTitleDisplayMode(state.depth > 1 || state.screen == "shorts" ? .inline : .large)
                    .toolbar {
                        if state.depth > 1 || state.root == "music" || state.root == "topic" {
                            ToolbarItem(placement: .topBarLeading) {
                                Button { model.core.back() } label: { Image(systemName: "chevron.backward") }
                                    .accessibilityLabel(model.text("Back"))
                            }
                        }
                        if state.screen == "home" || state.screen == "library" || state.screen == "subscriptions" {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { model.go("settings") } label: { Image(systemName: "gearshape") }
                                    .accessibilityLabel(model.text("Settings"))
                            }
                            if !state.kids {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button { showingAccount = true } label: {
                                        Image(systemName: google.profile == nil ? "person.crop.circle" : "person.crop.circle.badge.checkmark")
                                    }
                                    .accessibilityLabel("Google")
                                }
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if let video = state.watch, !["watch", "shorts", "nowPlaying"].contains(state.screen) {
                            MiniPlayback(model: model, transport: model.transport, video: video)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private func page(_ state: TubeState) -> some View {
        switch state.screen {
        case "home" where state.homeOff || state.kids:
            BrowsePage(model: model, state: state, mode: "subscriptions", showTopics: {})
        case "home":
            BrowsePage(model: model, state: state, mode: "home", showTopics: { showingTopics = true })
        case "subscriptions":
            BrowsePage(model: model, state: state, mode: "subscriptions", showTopics: {})
        case "search":
            BrowsePage(model: model, state: state, mode: "search", showTopics: {})
                .id(state.detail)
        case "library":
            LibraryPage(model: model, state: state, openAccount: { showingAccount = true })
        case "settings" where !state.kids:
            SettingsPage(model: model, state: state, openAccount: { showingAccount = true })
        case "local", "history":
            if state.videos.isEmpty {
                ContentUnavailableView(model.text("Nothing to show yet"), systemImage: state.screen == "history" ? "clock" : "play.rectangle")
                    .toolbar { if state.screen == "local" { manageListButton } }
            } else {
                CardGrid(model: model, cards: state.videos, hideThumbs: state.hideThumbs)
                    .toolbar { if state.screen == "local" || state.screen == "history" { manageListButton } }
            }
        case "channel", "playlist":
            CollectionPage(model: model, state: state).id(state.screen + "/" + state.detail)
        case "watch":
            if let video = state.watch {
                WatchPage(model: model, state: state, video: video, options: { showingPlayerOptions = true })
                    .toolbarVisibility(.hidden, for: .tabBar)
            }
        default:
            feature().id(state.screen + "/" + state.detail)
        }
    }

    private var manageListButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink {
                feature("manageList")
            } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel(model.text("Manage"))
        }
    }

    private func title(_ state: TubeState) -> String {
        if !state.title.isEmpty { return state.title }
        let key: String
        switch state.screen {
        case "home": key = state.homeOff || state.kids ? "Subscriptions" : "TubeHaus"
        case "subscriptions": key = "Subscriptions"
        case "shorts": key = "Shorts"
        case "library": key = "Library"
        case "settings", "settingsPage": key = "Settings"
        case "search": key = "Search"
        case "watch": key = "Video"
        case "music": key = "Music"
        case "nowPlaying": key = "Now playing"
        case "downloads": key = "Downloads"
        case "history": key = "History"
        case "channel": key = "Channel"
        case "playlist": key = "Playlist"
        case "manage": key = "Subscriptions"
        case "stats": key = "Wellbeing"
        default: key = "TubeHaus"
        }
        return model.text(key)
    }

    private func feature(_ name: String = "") -> some View {
        KotlinView { model.core.featureView(force: name) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func onboarding(_ state: TubeState) -> some View {
        NavigationStack {
            if state.onboard == "language" {
                List(model.languages) { language in
                    Button(language.title) { model.core.setLanguage(lang: language.id) }
                }
                .navigationTitle("Language")
            } else {
                VStack(spacing: 22) {
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 57)).foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text(model.text("Bring your subscriptions")).font(.largeTitle.bold())
                    Button { model.core.importFiles() } label: {
                        Label(model.text("Import subscriptions"), systemImage: "square.and.arrow.down")
                    }.buttonStyle(.glassProminent)
                    Button(model.text("Continue")) { model.core.welcome() }.buttonStyle(.glass)
                }
                .padding(32)
                .multilineTextAlignment(.center)
            }
        }
    }

    private func rotate(toFullscreen isFull: Bool) {
        guard model.state?.rotateFull == true, UIDevice.current.userInterfaceIdiom == .phone,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive }),
              scene.interfaceOrientation.isLandscape != isFull else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: isFull ? .landscapeRight : .portrait))
    }
}

@MainActor
private struct BrowsePage: View {
    @ObservedObject var model: TubeModel
    let state: TubeState
    let mode: String
    let showTopics: () -> Void
    @State private var query = ""
    @State private var filter = "ALL"
    @State private var discovery = false

    private var source: String { discovery ? "discover" : mode }
    private var matchingPage: Bool { model.browseContext == TubeModel.browseKey(source, search, filter, context) }
    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var context: String {
        [
            state.person, state.lang,
            mode == "home" ? String(model.homeRevision) : state.subsGroup,
            mode == "subscriptions" ? state.channels.map(\.id).sorted().joined(separator: ",") : "",
        ].joined(separator: "|")
    }

    var body: some View {
        Group {
            if mode == "search" {
                content.searchable(text: $query, prompt: Text(model.text("Search")))
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Picker(model.text("Filters"), selection: $filter) {
                                    Text(model.text("All")).tag("ALL")
                                    Text(model.text("Videos")).tag("VIDEOS")
                                    Text(model.text("Channels")).tag("CHANNELS")
                                    Text(model.text("Playlists")).tag("PLAYLISTS")
                                    if state.showShorts && !state.kids { Text("Shorts").tag("SHORT") }
                                }
                                NavigationLink {
                                    KotlinView { model.core.featureView(force: "search") }
                                        .navigationTitle(model.text("Search"))
                                } label: { Text(model.text("More filters")) }
                            } label: { Image(systemName: "line.3.horizontal.decrease") }
                            .accessibilityLabel(model.text("Filters"))
                        }
                    }
            } else {
                content
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            if mode == "home" {
                                Menu {
                                    Toggle(model.text("Discover"), isOn: $discovery)
                                    Button(model.text("Choose topics"), action: showTopics)
                                    if state.showMusic { Button(model.text("Music")) { model.go("music") } }
                                    Button(model.text("Live")) { model.go("topic", "Live") }
                                } label: { Image(systemName: "sparkle.magnifyingglass") }
                                .accessibilityLabel(model.text("Discover"))
                            } else {
                                Menu {
                                    if !state.groups.isEmpty {
                                        Picker(model.text("Subscriptions"), selection: Binding(
                                            get: { state.subsGroup }, set: { model.core.selectGroup(id: $0) }
                                        )) {
                                            if !state.subsHideAll { Text(model.text("All")).tag("") }
                                            ForEach(state.groups) { Text($0.title).tag($0.id) }
                                        }
                                    }
                                    Button(model.text("Manage subscriptions")) { model.go("manage") }
                                    Button(model.text("Import subscriptions")) { model.core.importFiles() }
                                } label: { Image(systemName: "line.3.horizontal.decrease") }
                                .accessibilityLabel(model.text("Subscriptions"))
                            }
                        }
                    }
            }
        }
        .onAppear {
            if mode == "search" && query.isEmpty { query = state.detail }
        }
        .task(id: [source, search, filter, context].joined(separator: "|")) {
            guard !(mode == "subscriptions" && (state.channels.isEmpty || state.subsFeedOff)) else { return }
            if mode == "search" && !search.isEmpty {
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else { return }
            }
            await model.load(source, query: search, filter: filter, context: context)
        }
    }

    @ViewBuilder
    private var content: some View {
        if mode == "search" && search.isEmpty {
            ContentUnavailableView(model.text("Search"), systemImage: "magnifyingglass")
        } else if mode == "subscriptions" && state.channels.isEmpty {
            ContentUnavailableView {
                Label(model.text("Subscriptions"), systemImage: "rectangle.stack")
            } description: {
                EmptyView()
            } actions: {
                Button(model.text("Import subscriptions")) { model.core.importFiles() }.buttonStyle(.glassProminent)
            }
        } else if mode == "subscriptions" && state.subsFeedOff {
            CardGrid(model: model, cards: state.channels, hideThumbs: state.hideThumbs)
        } else if !matchingPage || (model.items.isEmpty && model.loading) {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.items.isEmpty, let error = model.browseError {
            ContentUnavailableView {
                Label(model.text("Something went wrong"), systemImage: "wifi.exclamationmark")
            } description: { Text(error) } actions: {
                Button(model.text("Retry")) { Task { await refresh() } }.buttonStyle(.glass)
            }
        } else if model.items.isEmpty {
            ContentUnavailableView {
                Label(model.text("Nothing to show yet"), systemImage: "play.rectangle")
            } description: {
                EmptyView()
            } actions: {
                if mode == "home" && state.needsTopics {
                    Button(model.text("Choose topics"), action: showTopics).buttonStyle(.glassProminent)
                } else {
                    Button(model.text("Refresh")) { Task { await refresh() } }.buttonStyle(.glass)
                }
            }
        } else {
            CardGrid(model: model, cards: model.items, hideThumbs: state.hideThumbs) {
                if mode == "subscriptions" {
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(state.channels) { channel in
                                Button { model.open(channel) } label: {
                                    VStack(spacing: 5) {
                                        TubeArtwork(card: channel, hidden: state.hideThumbs)
                                            .frame(width: 46, height: 46).clipShape(Circle())
                                        Text(channel.title).font(.caption).lineLimit(1)
                                    }.frame(width: 79)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            } footer: {
                Rectangle().fill(.clear).frame(height: 16)
                    .task(id: model.items.last?.identity) {
                        guard mode != "subscriptions" else { return }
                        await model.load(source, query: search, filter: filter, context: context, more: true)
                    }
            }
            .refreshable { await refresh() }
        }
    }

    private func refresh() async {
        await model.load(source, query: search, filter: filter, context: context, force: true)
    }
}

@MainActor
struct CardGrid<Header: View, Footer: View>: View {
    @ObservedObject var model: TubeModel
    let cards: [TubeCard]
    let hideThumbs: Bool
    @ViewBuilder let header: () -> Header
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 480), spacing: 17)], alignment: .leading, spacing: 20) {
                    ForEach(cards, id: \.identity) { card in
                        Button { model.open(card) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                if !hideThumbs {
                                    TubeArtwork(card: card).aspectRatio(16 / 9, contentMode: .fit)
                                        .clipShape(.rect(cornerRadius: 17))
                                }
                                Text(card.title.isEmpty ? card.id : card.title)
                                    .font(.headline).multilineTextAlignment(.leading).lineLimit(2)
                                if !card.subtitle.isEmpty {
                                    Text(card.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .contextMenu {
                            if let url = card.youtubeURL { ShareLink(item: url) }
                        }
                    }
                }
                footer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

extension CardGrid where Header == EmptyView, Footer == EmptyView {
    init(model: TubeModel, cards: [TubeCard], hideThumbs: Bool) {
        self.init(model: model, cards: cards, hideThumbs: hideThumbs, header: { EmptyView() }, footer: { EmptyView() })
    }
}

struct TubeArtwork: View {
    let card: TubeCard
    var hidden = false

    var body: some View {
        Rectangle().fill(.quaternary)
            .overlay {
                if !hidden, let url = URL(string: card.image), url.scheme == "https" {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { placeholder }
                    }
                } else { placeholder }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    private var placeholder: some View {
        Image(systemName: card.kind == "channel" ? "person.crop.circle" : "play.rectangle")
            .font(.title2)
            .foregroundStyle(.secondary)
    }
}

@MainActor
private struct LibraryPage: View {
    @ObservedObject var model: TubeModel
    let state: TubeState
    let openAccount: () -> Void
    @State private var newList = false
    @State private var name = ""

    var body: some View {
        List {
            Section {
                row("History", "clock", "history")
                row("Watch later", "bookmark", "local", "wl")
                row("Liked videos", "hand.thumbsup", "local", "likes")
                row("Downloads", "arrow.down.circle", "downloads")
                if state.showMusic && !state.kids { row("Music", "music.note", "music") }
                if !state.kids { Button(action: openAccount) { Label(model.text("YouTube account"), systemImage: "person.crop.circle") } }
            }
            Section(model.text("Playlists")) {
                ForEach(state.lists) { list in
                    Button { model.go("local", list.id) } label: { Label(list.title, systemImage: "play.rectangle.on.rectangle") }
                }
                Button { name = ""; newList = true } label: {
                    Label(model.text("New playlist"), systemImage: "plus")
                }
            }
        }
        .alert(model.text("New playlist"), isPresented: $newList) {
            TextField(model.text("Name"), text: $name)
            Button(model.text("Create")) { model.core.createPlaylist(title: name) }
            Button(model.text("Cancel"), role: .cancel) {}
        }
    }

    private func row(_ title: String, _ icon: String, _ page: String, _ value: String = "") -> some View {
        Button { model.go(page, value) } label: { Label(model.text(title), systemImage: icon) }
    }
}

@MainActor
private struct SettingsPage: View {
    @ObservedObject var model: TubeModel
    let state: TubeState
    let openAccount: () -> Void

    var body: some View {
        Form {
            Section {
                Button(action: openAccount) { Label(model.text("Google account"), systemImage: "person.crop.circle") }
                Picker(model.text("Language"), selection: Binding(get: { state.lang }, set: { model.core.setLanguage(lang: $0) })) {
                    ForEach(model.languages) { Text($0.title).tag($0.id) }
                }
                Picker(model.text("Appearance"), selection: Binding(get: { state.dark }, set: { model.core.changeAppearance(mode: Int32($0)) })) {
                    Text(model.text("System")).tag(0)
                    Text(model.text("Light")).tag(1)
                    Text(model.text("Dark")).tag(2)
                    Text(model.text("Black")).tag(3)
                }
            }
            Section(model.text("Display")) {
                toggle("Home", key: "home", value: !state.homeOff)
                toggle("Shorts", key: "shorts", value: state.showShorts)
                toggle("Music", key: "music", value: state.showMusic)
                toggle("Thumbnails", key: "thumbnails", value: !state.hideThumbs)
                toggle("Full screen when turned sideways", key: "rotate", value: state.rotateFull)
            }
            Section {
                Button { model.core.importFiles() } label: { Label(model.text("Import"), systemImage: "square.and.arrow.down") }
                Button { model.go("settingsPage", "data") } label: { Label("TubeHaus Server", systemImage: "server.rack") }
                Button { model.go("settingsPage", "player") } label: { Label(model.text("More settings"), systemImage: "slider.horizontal.3") }
                Button { model.core.showUpdateNotes() } label: { Label(model.text("What's new"), systemImage: "sparkles") }
            }
        }
    }

    private func toggle(_ title: String, key: String, value: Bool) -> some View {
        Toggle(model.text(title), isOn: Binding(get: { value }, set: { model.core.changeFlag(key: key, value: $0) }))
    }
}

@MainActor
private struct TopicSelection: View {
    let model: TubeModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()

    var body: some View {
        NavigationStack {
            List {
                Section(model.text("What do you like to watch?")) {
                    ForEach(model.topics) { topic in
                        Button {
                            if selected.contains(topic.id) { selected.remove(topic.id) } else { selected.insert(topic.id) }
                        } label: {
                            HStack {
                                Text(topic.title).foregroundStyle(.primary)
                                Spacer()
                                if selected.contains(topic.id) { Image(systemName: "checkmark").accessibilityHidden(true) }
                            }
                        }
                        .accessibilityAddTraits(selected.contains(topic.id) ? [.isSelected] : [])
                    }
                }
            }
            .navigationTitle(model.text("Home"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(model.text("Close"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.text("Continue")) {
                        model.chooseTopics(selected)
                        dismiss()
                    }.disabled(selected.isEmpty)
                }
            }
        }
    }
}

@MainActor
private struct CollectionPage: View {
    @ObservedObject var model: TubeModel
    let state: TubeState
    @State private var tab = "VIDEOS"
    @State private var showingDetails = false

    private var isChannel: Bool { state.screen == "channel" }
    private var filter: String { isChannel ? tab : "" }
    private var identifier: String { TubeModel.browseKey(state.screen, state.detail, filter, state.person) }
    private var current: Bool { model.browseContext == identifier }
    private var name: String { current && !model.collectionTitle.isEmpty ? model.collectionTitle : state.title }

    var body: some View {
        Group {
            if !current || (model.loading && model.items.isEmpty) {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.browseError, model.items.isEmpty {
                ContentUnavailableView {
                    Label(model.text("Something went wrong"), systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button(model.text("Retry")) { Task { await load(force: true) } }.buttonStyle(.glass)
                }
            } else {
                CardGrid(model: model, cards: model.items, hideThumbs: state.hideThumbs) {
                    if isChannel {
                        HStack(spacing: 12) {
                            let channel = TubeCard(id: state.detail, title: name, kind: "channel", subtitle: "",
                                                   image: model.collectionImage, authorId: "", short: false)
                            if !state.hideThumbs {
                                TubeArtwork(card: channel).frame(width: 60, height: 60).clipShape(Circle())
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(name).font(.headline)
                                if !model.collectionSubtitle.isEmpty {
                                    Text(model.collectionSubtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button {
                                model.core.subscription(id: state.detail, title: name, image: model.collectionImage)
                            } label: {
                                Text(model.text(state.subscribed ? "Subscribed" : "Subscribe"))
                            }
                            .buttonStyle(.glass)
                        }
                        Picker(model.text("Channel"), selection: $tab) {
                            Text(model.text("Videos")).tag("VIDEOS")
                            if state.showShorts { Text("Shorts").tag("SHORTS") }
                            Text(model.text("Live")).tag("LIVE")
                            Text(model.text("Playlists")).tag("PLAYLISTS")
                        }.pickerStyle(.segmented)
                    }
                    if model.items.isEmpty {
                        Text(model.text("Nothing to show yet")).foregroundStyle(.secondary).padding(.vertical, 24)
                    }
                } footer: {
                    Rectangle().fill(.clear).frame(height: 14)
                        .task(id: model.items.last?.identity) {
                            guard !model.items.isEmpty else { return }
                            await load(more: true)
                        }
                }
                .refreshable { await load(force: true) }
            }
        }
        .task(id: identifier) { await load() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingDetails = true } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel(model.text("Details"))
            }
        }
        .sheet(isPresented: $showingDetails) {
            NavigationStack {
                KotlinView { model.core.featureView(force: "") }
                    .navigationTitle(name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showingDetails = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(model.text("Close"))
                        }
                    }
            }
            .onChange(of: model.state?.screen) { _, screen in
                if screen != state.screen { showingDetails = false }
            }
        }
    }

    private func load(more: Bool = false, force: Bool = false) async {
        await model.load(state.screen, query: state.detail, filter: filter, context: state.person, more: more, force: force)
    }
}
