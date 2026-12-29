import SwiftUI
import Security

enum Keychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.islam.tv",
        kSecAttrAccount as String: "xtream"
    ]
    static func save(_ account: Account?) {
        SecItemDelete(query as CFDictionary)
        guard let account, let data = try? JSONEncoder().encode(account) else { return }
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load() -> Account? {
        var q = query
        q[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }
}

struct Library {
    var categories: [MediaCategory] = []
    var items: [MediaItem] = []
    var counts: [String: Int] = [:]
}

@MainActor
final class Store: ObservableObject {
    @Published var account: Account?
    @Published var info = AccountInfo()
    @Published var libraries: [Kind: Library] = [:]
    @Published var loading: Set<Kind> = []
    @Published var errors: [Kind: String] = [:]
    @Published var favorites: [MediaItem] = []
    @Published var progress: [String: WatchProgress] = [:]
    @Published var playing: Playable?
    /// When the catalogs were last pulled from the server.
    var lastRefresh: Date?
    /// Built once when a catalog lands, never on every redraw.
    @Published private(set) var trending: [MediaItem] = []
    /// What the last catalog load did, shown in settings so a failure is visible.
    @Published private(set) var lastLoad = ""
    @Published private(set) var lastLoadSeconds: Double = 0
    private var newestByKind: [Kind: [MediaItem]] = [:]
    private var refreshing = false
    /// Channels around the current one, for next / previous.
    var queue: [Playable] = []

    var api: Xtream? { account.map { Xtream(account: $0) } }

    init() {
        account = Keychain.load()
        loadUserData()
    }

    func login(server: String, username: String, password: String) async throws {
        guard let new = Xtream.normalize(server: server, username: username, password: password) else {
            throw XtreamError.badURL
        }
        info = try await Xtream(account: new).login()
        Keychain.save(new)
        account = new
        loadUserData()
    }

    func refreshInfo() async {
        if let api, let fresh = try? await api.login() { info = fresh }
    }

    func logout() {
        Keychain.save(nil)
        account = nil
        libraries = [:]
        errors = [:]
        favorites = []
        progress = [:]
        playing = nil
        trending = []
        newestByKind = [:]
    }

    // MARK: Catalog (cached on disk, refreshed from the server once per launch)

    private var fresh: Set<Kind> = []
    private var accountKey: String {
        let raw = (account?.server ?? "") + "|" + (account?.username ?? "")
        return Data(raw.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
    }
    private func cacheFile(_ name: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(String(accountKey.suffix(80)) + "-" + name + ".json")
    }

    func load(_ kind: Kind, force: Bool = false) async {
        guard let api, !loading.contains(kind), force || !fresh.contains(kind) else { return }
        loading.insert(kind)
        errors[kind] = nil
        defer { loading.remove(kind) }

        let actions: (String, String)
        switch kind {
        case .live: actions = ("get_live_categories", "get_live_streams")
        case .movie: actions = ("get_vod_categories", "get_vod_streams")
        case .series: actions = ("get_series_categories", "get_series")
        }
        let catFile = cacheFile(kind.rawValue + "-cat"), itemFile = cacheFile(kind.rawValue + "-items")

        // The copy on disk is read and parsed off the main actor too.
        if libraries[kind] == nil, let cached = await Self.cachedLibrary(catFile, itemFile, kind) {
            libraries[kind] = cached
        }

        let started = Date()
        do {
            let c = try await api.fetch(actions.0)
            let i = try await api.fetch(actions.1)
            let lib = try await Self.parse(c, i, kind)
            guard account == api.account else { return }
            libraries[kind] = lib
            fresh.insert(kind)
            rebuildShelves()
            try? c.write(to: catFile)
            try? i.write(to: itemFile)
            lastLoadSeconds = Date().timeIntervalSince(started)
            lastLoad = kind.rawValue + " • " + String(lib.items.count) + " • "
                + String(format: "%.1f", lastLoadSeconds) + "s"
        } catch {
            errors[kind] = error.localizedDescription
            lastLoad = kind.rawValue + " • " + error.localizedDescription
        }
    }

    private nonisolated static func cachedLibrary(_ catFile: URL, _ itemFile: URL, _ kind: Kind) async -> Library? {
        guard let c = try? Data(contentsOf: catFile), let i = try? Data(contentsOf: itemFile) else { return nil }
        return try? await parse(c, i, kind)
    }

    private nonisolated static func parse(_ c: Data, _ i: Data, _ kind: Kind) async throws -> Library {
        let items = try Xtream.items(i, kind: kind)
        return Library(categories: try Xtream.categories(c),
                       items: items,
                       counts: Dictionary(grouping: items, by: { $0.categoryID }).mapValues { $0.count })
    }

    // MARK: Favorites and watch progress

    private func loadUserData() {
        fresh = []
        let d = UserDefaults.standard
        favorites = d.data(forKey: "fav-" + accountKey).flatMap { try? JSONDecoder().decode([MediaItem].self, from: $0) } ?? []
        progress = d.data(forKey: "prog-" + accountKey).flatMap { try? JSONDecoder().decode([String: WatchProgress].self, from: $0) } ?? [:]
    }
    private func saveFavorites() {
        UserDefaults.standard.set(try? JSONEncoder().encode(favorites), forKey: "fav-" + accountKey)
    }
    private func saveProgress() {
        UserDefaults.standard.set(try? JSONEncoder().encode(progress), forKey: "prog-" + accountKey)
    }

    /// Pulls the account's history and favourites from the cloud, keeps the newest
    /// entry for each video, then pushes everything local back up.
    func syncWithCloud() async {
        guard Supabase.shared.isSignedIn else { return }
        for row in await Supabase.shared.fetchProgress() {
            let saved = WatchProgress(id: row.video_id, item: row.item, episodeID: row.episode_id,
                                      episodeExt: row.episode_ext, title: row.title,
                                      position: row.position, duration: row.duration,
                                      date: Supabase.date(from: row.updated_at))
            if let local = progress[row.video_id] {
                if saved.date > local.date { progress[row.video_id] = saved }
            } else {
                progress[row.video_id] = saved
            }
        }
        saveProgress()
        let remoteFavorites = await Supabase.shared.fetchFavorites()
        for row in remoteFavorites where !favorites.contains(where: { $0.id == row.item_id }) {
            favorites.append(row.item)
        }
        saveFavorites()
        for saved in progress.values { await Supabase.shared.push(saved) }
    }

    func isFavorite(_ item: MediaItem) -> Bool { favorites.contains { $0.id == item.id } }
    func toggleFavorite(_ item: MediaItem) {
        if isFavorite(item) {
            favorites.removeAll { $0.id == item.id }
            saveFavorites()
            Task { await Supabase.shared.removeFavorite(item.id) }
        } else {
            favorites.insert(item, at: 0)
            saveFavorites()
            Task { await Supabase.shared.pushFavorite(item) }
        }
    }

    var continueWatching: [WatchProgress] {
        var seen = Set<String>()
        // One card per movie or series: the most recent one.
        return progress.values.sorted { $0.date > $1.date }
            .filter { seen.insert($0.item.id).inserted }
            .filter { !$0.finished }
    }

    func record(_ video: Playable, position: Int, duration: Int) {
        guard !video.isLive, duration > 0, position > 5_000 else { return }
        let saved = WatchProgress(id: video.id, item: video.item, episodeID: video.episodeID,
                                  episodeExt: video.urls.first?.pathExtension, title: video.title,
                                  position: position, duration: duration, date: Date())
        progress[video.id] = saved
        saveProgress()
        Task { await Supabase.shared.push(saved) }
    }
    func removeProgress(itemID: String) {
        progress = progress.filter { $0.value.item.id != itemID }
        saveProgress()
    }
    func clearHistory() {
        progress = [:]
        saveProgress()
    }

    // MARK: Playback

    func playable(_ item: MediaItem) -> Playable? {
        guard let api else { return nil }
        let urls: [URL]
        switch item.kind {
        case .live: urls = api.liveURLs(item.streamID)
        case .movie: urls = [api.movieURL(item.streamID, ext: item.ext)].compactMap { $0 }
        case .series: return nil
        }
        return Playable(id: item.id, title: item.name, urls: urls, isLive: item.kind == .live, item: item, episodeID: nil)
    }

    func playable(_ episode: Episode, of series: MediaItem) -> Playable? {
        guard let url = api?.episodeURL(episode.id, ext: episode.ext) else { return nil }
        let title = series.name + " • " + L.t("م\(episode.season) ح\(episode.number)", "S\(episode.season) E\(episode.number)")
        return Playable(id: "ep-" + episode.id, title: title, urls: [url], isLive: false, item: series, episodeID: episode.id)
    }

    func resume(_ saved: WatchProgress) {
        if let episodeID = saved.episodeID {
            guard let url = api?.episodeURL(episodeID, ext: saved.episodeExt ?? "") else { return }
            queue = []
            playing = Playable(id: saved.id, title: saved.title, urls: [url], isLive: false, item: saved.item, episodeID: episodeID)
        } else if let video = playable(saved.item) {
            play(video)
        }
    }

    func play(_ video: Playable, queue: [Playable] = []) {
        self.queue = queue
        playing = video
    }

    func step(_ delta: Int) {
        guard let current = playing, let index = queue.firstIndex(where: { $0.id == current.id }) else { return }
        let next = index + delta
        if queue.indices.contains(next) { playing = queue[next] }
    }

    // MARK: Home

    /// The newest films or series that actually have artwork.
    func newest(_ kind: Kind, limit: Int = 18) -> [MediaItem] {
        Array((newestByKind[kind] ?? []).prefix(limit))
    }

    /// Nothing on an Xtream server says "trending", so this ranks what the provider
    /// actually has: a high rating first, then a recent release year, then how
    /// recently it landed. Sorted off the main thread, once per catalog load, so a
    /// big catalog can never freeze the screen.
    private func rebuildShelves() {
        let movies = libraries[.movie]?.items ?? []
        let series = libraries[.series]?.items ?? []
        guard !movies.isEmpty || !series.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            let ranked = Store.rank(movies + series)
            let newestMovies = Store.newestList(movies)
            let newestSeries = Store.newestList(series)
            await MainActor.run {
                self.trending = ranked
                self.newestByKind[.movie] = newestMovies
                self.newestByKind[.series] = newestSeries
            }
        }
    }

    nonisolated static func rank(_ pool: [MediaItem]) -> [MediaItem] {
        guard !pool.isEmpty else { return [] }
        let now = Date().timeIntervalSince1970
        func score(_ item: MediaItem) -> Double {
            var total = 0.0
            if let rating = Double(item.rating), rating > 0 { total += min(rating, 10) * 6 }
            if let year = item.year { total += Double(year - 1960) * 0.9 }
            if item.added > 0 {
                let days = max(0, (now - Double(item.added)) / 86_400)
                if days < 540 { total += (540 - days) / 27 }
            }
            return total
        }
        let ranked = pool.filter { !$0.image.isEmpty }.sorted { score($0) > score($1) }
        var out: [MediaItem] = []
        var seen = Set<String>()
        for item in ranked {
            let key = item.name.lowercased().trimmingCharacters(in: .whitespaces)
            if seen.insert(key).inserted { out.append(item) }
            if out.count >= 24 { break }
        }
        return out.isEmpty ? Array(pool.filter { !$0.image.isEmpty }.prefix(24)) : out
    }

    nonisolated static func newestList(_ items: [MediaItem]) -> [MediaItem] {
        Array(items.filter { !$0.image.isEmpty }.sorted { $0.added > $1.added }.prefix(30))
    }

    /// Fills the home screen on first open, or again when asked.
    private var homeRunning = false

    func loadHome(force: Bool = false) async {
        guard !homeRunning else { return }
        homeRunning = true
        defer { homeRunning = false }
        for kind in [Kind.movie, Kind.series] {
            if force || libraries[kind] == nil { await load(kind, force: force) }
        }
    }

    /// True while the first catalog is still on its way.
    var loadingHome: Bool {
        loading.contains(.movie) || loading.contains(.series)
    }

    /// The first catalog error, if the home screen has nothing to show.
    var homeError: String? {
        errors[.movie] ?? errors[.series]
    }

    // MARK: Refresh

    func refreshAll() async {
        guard !refreshing else { return }
        refreshing = true
        for kind in Kind.allCases { await load(kind, force: true) }
        refreshing = false
        lastRefresh = Date()
    }

    /// Called whenever the app comes back to the front.
    func afterForeground() async {
        await syncWithCloud()
        await refreshInfo()
        let minutes = Settings.shared.refreshMinutes
        guard minutes > 0 else { return }
        let due = lastRefresh.map { Date().timeIntervalSince($0) > Double(minutes) * 60 } ?? false
        if due { await refreshAll() }
    }
}
