import SwiftUI
import TubeHausKit

@main
@MainActor
struct TubeHausApp: App {
    init() { setUpCommentTranslation() }

    @StateObject private var model = TubeModel()
    @StateObject private var google = GoogleAccount()

    var body: some Scene {
        WindowGroup {
            TubeRoot(model: model, google: google)
                .commentTranslation()
                .onOpenURL { url in
                    if google.handle(url) { return }
                    guard url.scheme == "tubehaus",
                          let link = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                              .queryItems?.first(where: { $0.name == "url" })?.value
                    else { return }
                    MainKt.openShared(link: link)
                }
        }
    }
}

struct TubeCard: Decodable, Identifiable {
    let id: String
    let title: String
    let kind: String
    let subtitle: String
    let image: String
    let authorId: String
    let short: Bool

    var identity: String { "\(kind):\(id)" }
    var youtubeURL: URL? {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "www.youtube.com"
        switch kind {
        case "channel":
            url.path = "/channel/\(id)"
        case "playlist":
            url.path = "/playlist"
            url.queryItems = [URLQueryItem(name: "list", value: id)]
        default:
            url.path = "/watch"
            url.queryItems = [URLQueryItem(name: "v", value: id)]
        }
        return url.url
    }
}

struct TubeChoice: Decodable, Identifiable {
    let id: String
    let title: String
}

private struct TubePage: Decodable {
    let items: [TubeCard]
    let next: String?
    let title: String
    let subtitle: String
    let image: String
}

struct TubeState: Decodable {
    let root: String
    let screen: String
    let detail: String
    let title: String
    let depth: Int
    let canBack: Bool
    let fullscreen: Bool
    let lang: String
    let dark: Int
    let night: Int
    let person: String
    let homeOff: Bool
    let kids: Bool
    let showShorts: Bool
    let showMusic: Bool
    let hideThumbs: Bool
    let hideRelated: Bool
    let rotateFull: Bool
    let subsFeedOff: Bool
    let subsHideAll: Bool
    let onboard: String
    let needsTopics: Bool
    let subsGroup: String
    let groups: [TubeChoice]
    let channels: [TubeCard]
    let lists: [TubeChoice]
    let videos: [TubeCard]
    let watch: TubeCard?
    let saved: Bool
    let liked: Bool
    let loading: Bool
    let error: String?
    let errorAge: Bool
    let description: String
    let related: [TubeCard]
    let captions: Bool
    let hasCaptions: Bool
    let qualities: [Int]
    let quality: Int
    let canPip: Bool
    let music: Bool
    let update: String?
    let reminder: String?
    let overlay: Bool
    let subscribed: Bool

    var darkScheme: ColorScheme? {
        switch dark {
        case 1: return .light
        case 2, 3: return .dark
        default: return nil
        }
    }
}

struct TubeTransport: Decodable {
    var playing: Bool = false
    var buffering: Bool = false
    var position: Int64 = 0
    var duration: Int64 = 0
}

final class TransportModel: ObservableObject {
    @Published var value = TubeTransport()
}

@MainActor
final class TubeModel: ObservableObject {
    let core = NativeApp()
    let transport = TransportModel()
    @Published private(set) var state: TubeState?
    @Published private(set) var items: [TubeCard] = []
    @Published private(set) var loading = false
    @Published private(set) var browseContext = ""
    @Published private(set) var browseError: String?
    @Published private(set) var collectionTitle = ""
    @Published private(set) var collectionSubtitle = ""
    @Published private(set) var collectionImage = ""
    @Published private(set) var homeRevision = 0
    private var next: String?
    private var request = UUID()
    private var context = ""

    init() {
        core.observe(onState: { [weak self] json in
            guard let self, let updated = Self.decode(TubeState.self, json) else { return }
            self.state = updated
        }, onTransport: { [weak self] json in
            guard let value = Self.decode(TubeTransport.self, json) else { return }
            self?.transport.value = value
        })
    }

    var languages: [TubeChoice] { Self.decode([TubeChoice].self, core.languages()) ?? [] }
    var topics: [TubeChoice] { Self.decode([TubeChoice].self, core.topics()) ?? [] }

    func chooseTopics(_ ids: Set<String>) {
        core.chooseTopics(topics: ids.sorted().joined(separator: ","))
        homeRevision += 1
    }

    func text(_ key: String) -> String { core.text(key: key) }
    func go(_ screen: String, _ value: String = "") { core.go(screen: screen, value: value) }
    func open(_ card: TubeCard) {
        core.openCard(id: card.id, title: card.title, subtitle: card.subtitle, kind: card.kind,
                      authorId: card.authorId, short: card.short)
    }
    func player(_ action: String, _ value: Int = 0) { core.player(action: action, value: Int32(clamping: value)) }

    func load(_ kind: String, query: String = "", filter: String = "ALL", context newContext: String = "",
              more: Bool = false, force: Bool = false) async {
        let identifier = Self.browseKey(kind, query, filter, newContext)
        let samePage = identifier == context
        guard !more || (samePage && !loading && next != nil) else { return }
        guard more || force || !samePage || (items.isEmpty && !loading) else { return }
        request = UUID()
        let id = request
        if !samePage || !more {
            if !samePage {
                items = []
                collectionTitle = ""
                collectionSubtitle = ""
                collectionImage = ""
            }
            context = identifier
            browseContext = identifier
            next = nil
        }
        browseError = nil
        if kind == "search" && query.isEmpty {
            items = []
            loading = false
            core.cancelBrowse()
            return
        }
        loading = true
        core.browse(kind: kind, query: query, filter: filter,
                    continuation: more ? next ?? "" : "",
                    excluded: more ? items.map(\.id).joined(separator: ",") : "",
                    refresh: force) { [weak self] data, error in
            guard let self, self.request == id else { return }
            self.loading = false
            self.browseError = error
            guard let data, let page = Self.decode(TubePage.self, data) else { return }
            var known = Set(more ? self.items.map(\.identity) : [])
            let added = page.items.filter { known.insert($0.identity).inserted }
            if !more {
                self.collectionTitle = page.title
                self.collectionSubtitle = page.subtitle
                self.collectionImage = page.image
            }
            self.items = (more ? self.items : []) + added
            self.next = more && added.isEmpty ? nil : page.next
        }
        while loading && request == id && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    static func browseKey(_ kind: String, _ query: String, _ filter: String, _ context: String) -> String {
        [kind, query, filter, context].joined(separator: "\u{1f}")
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ value: String) -> T? {
        try? JSONDecoder().decode(type, from: Data(value.utf8))
    }
}

struct KotlinView: UIViewControllerRepresentable {
    let controller: @MainActor () -> UIViewController

    func makeUIViewController(context: Context) -> UIViewController { controller() }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
