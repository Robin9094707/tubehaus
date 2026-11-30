import GoogleSignIn
import GoogleSignInSwift
import SwiftUI

@MainActor
final class GoogleAccount: ObservableObject {
    struct Profile {
        let name: String
        let email: String
        let image: URL?
    }

    private static let youtubeScope = "https://www.googleapis.com/auth/youtube.readonly"
    @Published private(set) var profile: Profile?
    @Published private(set) var hasYouTubeAccess = false
    @Published private(set) var working = false
    @Published private(set) var error: String?
    @Published private(set) var sessionID = UUID()
    private var restored = false

    var configured: Bool {
        let info = Bundle.main
        guard let id = info.object(forInfoDictionaryKey: "GIDClientID") as? String,
              id.range(of: #"^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil,
              let urlTypes = info.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        else { return false }
        let scheme = id.split(separator: ".").reversed().joined(separator: ".")
        return urlTypes.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains(scheme) == true }
    }

    func handle(_ url: URL) -> Bool {
        configured && GIDSignIn.sharedInstance.handle(url)
    }

    func restore() async {
        guard configured, !restored, !working else { return }
        restored = true
        working = true
        defer { working = false }
        if let user = try? await GIDSignIn.sharedInstance.restorePreviousSignIn() {
            update(user)
        }
    }

    func signIn() async {
        guard configured, !working, let host = presenter else { return }
        working = true
        error = nil
        restored = true
        defer { working = false }
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: host)
            update(result.user)
        } catch {
            record(error)
        }
    }

    func authorizeYouTube() async {
        guard configured, !working, !hasYouTubeAccess, let host = presenter,
              let user = GIDSignIn.sharedInstance.currentUser else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            let result = try await user.addScopes([Self.youtubeScope], presenting: host)
            update(result.user)
        } catch {
            record(error)
        }
    }

    func signOut() {
        GIDSignIn.sharedInstance.signOut()
        update(nil)
        error = nil
    }

    func youtubePage(_ collection: YouTubeCollection, pageToken: String?) async throws -> YouTubePage {
        guard hasYouTubeAccess, let user = GIDSignIn.sharedInstance.currentUser else { throw AccountError.signIn }
        let session = sessionID
        let currentUser = try await user.refreshTokensIfNeeded()
        try Task.checkCancellation()
        guard sessionID == session else { throw CancellationError() }

        var address = URLComponents()
        address.scheme = "https"
        address.host = "www.googleapis.com"
        address.path = "/youtube/v3/" + collection.endpoint
        address.queryItems = [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "maxResults", value: "50"),
            collection.filter,
        ]
        if let pageToken { address.queryItems?.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        guard let url = address.url else { throw AccountError.response }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("Bearer " + currentUser.accessToken.tokenString, forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard sessionID == session else { throw CancellationError() }
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            if let message = try? JSONDecoder().decode(YouTubeError.self, from: data).error.message {
                throw AccountError.api(message)
            }
            throw AccountError.response
        }
        return try JSONDecoder().decode(YouTubePage.self, from: data)
    }

    private func update(_ user: GIDGoogleUser?) {
        profile = user?.profile.map { Profile(name: $0.name, email: $0.email, image: $0.imageURL(withDimension: 156)) }
        hasYouTubeAccess = user?.grantedScopes?.contains(Self.youtubeScope) == true
        sessionID = UUID()
    }

    private func record(_ failure: Error) {
        let nsError = failure as NSError
        // Google Sign-In's documented user-cancelled code.
        if nsError.domain == kGIDSignInErrorDomain && nsError.code == -5 { return }
        error = failure.localizedDescription
    }

    private var presenter: UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

private enum AccountError: LocalizedError {
    case signIn, response, api(String)

    var errorDescription: String? {
        switch self {
        case .signIn: return "Connect your YouTube account and try again."
        case .response: return "YouTube could not load this page. Try again."
        case let .api(message): return message
        }
    }
}

private struct YouTubeError: Decodable {
    struct Detail: Decodable { let message: String }
    let error: Detail
}

enum YouTubeCollection: Hashable {
    case subscriptions
    case playlists
    case playlist(id: String, title: String)

    var endpoint: String {
        switch self {
        case .subscriptions: return "subscriptions"
        case .playlists: return "playlists"
        case .playlist: return "playlistItems"
        }
    }

    var filter: URLQueryItem {
        switch self {
        case let .playlist(id, _): return URLQueryItem(name: "playlistId", value: id)
        default: return URLQueryItem(name: "mine", value: "true")
        }
    }

    func link(_ item: YouTubePage.Item) -> URL? {
        var result = URLComponents()
        result.scheme = "https"
        result.host = "www.youtube.com"
        switch self {
        case .subscriptions:
            guard let channel = item.snippet.resourceId?.channelId else { return nil }
            result.path = "/channel/" + channel
        case .playlists:
            result.path = "/playlist"
            result.queryItems = [URLQueryItem(name: "list", value: item.id)]
        case .playlist:
            guard let video = item.snippet.resourceId?.videoId else { return nil }
            result.path = "/watch"
            result.queryItems = [URLQueryItem(name: "v", value: video)]
        }
        return result.url
    }
}

struct YouTubePage: Decodable {
    struct Item: Decodable, Identifiable {
        struct Snippet: Decodable {
            struct Resource: Decodable { let channelId: String?; let videoId: String? }
            struct Thumbnail: Decodable { let url: URL }
            let title: String
            let resourceId: Resource?
            let thumbnails: [String: Thumbnail]?
            var image: URL? { (thumbnails?["medium"] ?? thumbnails?["default"])?.url }
        }
        let id: String
        let snippet: Snippet
    }

    let items: [Item]
    let nextPageToken: String?
}

@MainActor
struct GoogleAccountView: View {
    @ObservedObject var account: GoogleAccount
    let german: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let profile = account.profile {
                    Section {
                        HStack(spacing: 15) {
                            AsyncImage(url: profile.image) { phase in
                                if let picture = phase.image { picture.resizable().scaledToFill() }
                                else { Image(systemName: "person.crop.circle").font(.largeTitle).foregroundStyle(.secondary) }
                            }
                            .frame(width: 57, height: 57)
                            .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(profile.name).font(.headline)
                                Text(profile.email).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }

                    Section {
                        if account.hasYouTubeAccess {
                            NavigationLink(value: YouTubeCollection.subscriptions) {
                                Label(t("Abos", "Subscriptions"), systemImage: "rectangle.stack")
                            }
                            NavigationLink(value: YouTubeCollection.playlists) {
                                Label(t("Playlists", "Playlists"), systemImage: "play.rectangle.on.rectangle")
                            }
                        } else {
                            Button {
                                Task { await account.authorizeYouTube() }
                            } label: {
                                Label(t("YouTube verbinden", "Connect YouTube"), systemImage: "link")
                            }
                        }
                    } footer: {
                        Text(t("TubeHaus liest deine YouTube-Abos und eigenen Playlists mit deiner Erlaubnis.",
                               "TubeHaus reads your YouTube subscriptions and playlists with your permission."))
                    }

                    Button(t("Abmelden", "Sign out"), role: .destructive) { account.signOut() }
                } else {
                    Section {
                        if account.configured {
                            GoogleSignInButton { Task { await account.signIn() } }
                                .frame(maxWidth: .infinity)
                        } else {
                            ContentUnavailableView {
                                Label(t("Google-Anmeldung nicht eingerichtet", "Google sign-in is not configured"), systemImage: "person.crop.circle.badge.exclamationmark")
                            } description: {
                                Text(t("Dieser Build benötigt eine iOS-OAuth-Client-ID für TubeHaus.",
                                       "This build needs an iOS OAuth client ID for TubeHaus."))
                            }
                        }
                    }
                }
                if let error = account.error { Text(error).foregroundStyle(.red) }
                if account.working { ProgressView().frame(maxWidth: .infinity, alignment: .center) }
            }
            .disabled(account.working)
            .navigationTitle(t("Google-Konto", "Google account"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(t("Schließen", "Close"))
                }
            }
            .navigationDestination(for: YouTubeCollection.self) {
                YouTubeLibraryView(account: account, collection: $0, german: german)
            }
        }
        .task { await account.restore() }
    }

    private func t(_ de: String, _ en: String) -> String { german ? de : en }
}

@MainActor
private struct YouTubeLibraryView: View {
    @ObservedObject var account: GoogleAccount
    let collection: YouTubeCollection
    let german: Bool

    @State private var items: [YouTubePage.Item] = []
    @State private var next: String?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        List {
            ForEach(items) { item in
                if case .playlists = collection {
                    NavigationLink(value: YouTubeCollection.playlist(id: item.id, title: item.snippet.title)) { row(item) }
                } else if let url = collection.link(item) {
                    Link(destination: url) { row(item) }
                } else {
                    row(item)
                }
            }
            if working {
                ProgressView().frame(maxWidth: .infinity)
            } else if let error {
                Text(error).foregroundStyle(.secondary)
                Button(german ? "Erneut versuchen" : "Try again") { Task { await load(more: !items.isEmpty) } }
            } else if next != nil {
                Button(german ? "Mehr laden" : "Load more") { Task { await load(more: true) } }
            } else if items.isEmpty {
                Text(german ? "Keine Einträge" : "No items").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(title)
        .refreshable { await load(more: false) }
        .task(id: account.sessionID) {
            items = []
            next = nil
            await load(more: false)
        }
    }

    private var title: String {
        switch collection {
        case .subscriptions: return german ? "YouTube-Abos" : "YouTube subscriptions"
        case .playlists: return "YouTube Playlists"
        case let .playlist(_, title): return title
        }
    }

    private func row(_ item: YouTubePage.Item) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.snippet.image) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else { Color.secondary.opacity(0.11).overlay { Image(systemName: "play.rectangle") } }
            }
            .frame(width: 64, height: 44)
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)
            Text(item.snippet.title).foregroundStyle(.primary).lineLimit(2)
        }
    }

    private func load(more: Bool) async {
        guard !working else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            let page = try await account.youtubePage(collection, pageToken: more ? next : nil)
            var known = Set(more ? items.map(\.id) : [])
            items = (more ? items : []) + page.items.filter { known.insert($0.id).inserted }
            next = page.nextPageToken
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}
