import SwiftUI

struct MainView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label(L.t("الرئيسية", "Home"), systemImage: "house.fill") }
            ForEach(Kind.allCases) { kind in
                SectionView(kind: kind)
                    .tabItem { Label(kind.title, systemImage: kind.icon) }
            }
            SettingsView()
                .tabItem { Label(L.t("الإعدادات", "Settings"), systemImage: "gearshape.fill") }
        }
    }
}

/// Destination for any item: series and movies get a details page.
struct ItemLink<Content: View>: View {
    @EnvironmentObject var store: Store
    let item: MediaItem
    var queue: [MediaItem] = []
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if item.kind == .live {
                Button(action: playLive, label: content)
            } else {
                NavigationLink(value: item, label: content)
            }
        }
        .buttonStyle(.plain)
        .contextMenu { FavoriteButton(item: item) }
    }

    private func playLive() {
        guard let video = store.playable(item) else { return }
        store.play(video, queue: queue.compactMap { store.playable($0) })
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var store: Store

    private var isEmpty: Bool {
        store.trending.isEmpty && store.continueWatching.isEmpty && store.favorites.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        if let hero = store.trending.first {
                            HeroCard(item: hero, queue: store.trending)
                        }
                        if !store.continueWatching.isEmpty { continueRow }
                        if !store.trending.isEmpty {
                            MediaRow(title: L.t("الأكثر رواجًا", "Trending now"), items: store.trending)
                        }
                        newestRow(.movie)
                        newestRow(.series)
                        ForEach(Kind.allCases) { kind in favoriteRow(kind) }
                        if isEmpty {
                            if store.loadingHome {
                                loadingState
                            } else if let message = store.homeError {
                                errorState(message)
                            } else {
                                welcome
                            }
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            .navigationTitle("Falak")
            .navigationDestination(for: MediaItem.self) { DetailsView(item: $0) }
            .refreshable { await store.loadHome(force: true) }
        }
        .task { await store.loadHome() }
    }

    private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(L.t("بيجيب القنوات والأفلام…", "Fetching the channels and films…"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.orange)
            Text(L.t("مش قادر أجيب المحتوى", "I could not load the catalog")).font(.headline)
            Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(L.t("حاول تاني", "Try again")) {
                Task { await store.loadHome(force: true) }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 50)
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label(L.t("أهلاً بيك", "Welcome"), systemImage: "sparkles.tv")
        } description: {
            Text(L.t("اللي تتفرج عليه والمفضلة هيظهروا هنا",
                     "What you watch and your favourites will show up here"))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var continueRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L.t("كمّل المشاهدة", "Continue watching")).font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(store.continueWatching) { saved in
                        Button { store.resume(saved) } label: { ContinueCard(saved: saved) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(L.t("شيل من القايمة", "Remove from the list"), role: .destructive) {
                                    store.removeProgress(itemID: saved.item.id)
                                }
                            }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private func newestRow(_ kind: Kind) -> some View {
        let items = store.newest(kind)
        if !items.isEmpty {
            MediaRow(title: kind == .movie ? L.t("أفلام جديدة", "New movies") : L.t("مسلسلات جديدة", "New series"),
                     items: items)
        }
    }

    @ViewBuilder
    private func favoriteRow(_ kind: Kind) -> some View {
        let list = store.favorites.filter { $0.kind == kind }
        if !list.isEmpty {
            MediaRow(title: L.t("المفضلة", "Favourites") + " • " + kind.title, items: list)
        }
    }
}

/// One horizontal shelf of posters.
struct MediaRow: View {
    let title: String
    let items: [MediaItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        ItemLink(item: item, queue: item.kind == .live ? items : []) {
                            Poster(item: item).frame(width: 120)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

/// The big banner at the top of the home screen.
struct HeroCard: View {
    @EnvironmentObject var store: Store
    let item: MediaItem
    var queue: [MediaItem] = []

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.white.opacity(0.06)
                .frame(height: 340)
                .overlay {
                    RemoteImage(url: item.image, placeholder: item.kind.icon, width: 420)
                }
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.9)],
                           startPoint: .center, endPoint: .bottom)
                .frame(height: 340)
            VStack(alignment: .leading, spacing: 12) {
                Text(item.kind.title)
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .card(12)
                Text(item.name).font(.title.bold()).lineLimit(2)
                HStack(spacing: 12) {
                    action
                    favorite
                }
            }
            .padding(18)
        }
        .frame(height: 340)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private var action: some View {
        if item.kind == .series {
            NavigationLink(value: item) { playLabel }
                .buttonStyle(.plain)
        } else {
            Button(action: play) { playLabel }
                .buttonStyle(.plain)
        }
    }

    private var playLabel: some View {
        Label(L.t("شغّل", "Play"), systemImage: "play.fill")
            .bold()
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .background(Theme.accent.opacity(0.9), in: Capsule())
    }

    private var favorite: some View {
        Button { store.toggleFavorite(item) } label: {
            Image(systemName: store.isFavorite(item) ? "heart.fill" : "heart")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .glass(Circle(), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func play() {
        guard let video = store.playable(item) else { return }
        store.play(video, queue: queue.compactMap { store.playable($0) })
    }
}

struct ContinueCard: View {
    let saved: WatchProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.white.opacity(0.06)
                .frame(width: 210, height: 118)
                .overlay { RemoteImage(url: saved.item.image, placeholder: saved.item.kind.icon, width: 210) }
                .overlay { Image(systemName: "play.fill").font(.title2).padding(14).glass(Circle()) }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            ProgressView(value: saved.fraction)
            Text(saved.title).font(.caption).lineLimit(1)
        }
        .frame(width: 210)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: Settings
    @ObservedObject private var updater = Updater.shared
    @State private var confirmLogout = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row(L.t("المستخدم", "User"), store.account?.username ?? "")
                    row(L.t("السيرفر", "Server"), store.account?.server ?? "")
                    if let date = store.info.expires {
                        row(L.t("الاشتراك لحد", "Subscription ends"),
                            date.formatted(date: .long, time: .omitted))
                    }
                    if !store.info.maxConnections.isEmpty {
                        row(L.t("الأجهزة المتصلة", "Connected devices"),
                            "\(store.info.active) / \(store.info.maxConnections)")
                    }
                } header: {
                    Text(L.t("الحساب", "Account"))
                }

                Section {
                    Picker(selection: $settings.language) {
                        Text("العربية").tag("ar")
                        Text("English").tag("en")
                    } label: {
                        Text(L.t("لغة التطبيق", "App language"))
                    }
                } header: {
                    Text(L.t("اللغة", "Language"))
                }

                Section {
                    Toggle(isOn: $settings.autoplayNext) {
                        Text(L.t("تشغيل الحلقة اللي بعدها تلقائيًا", "Autoplay the next episode"))
                    }
                } header: {
                    Text(L.t("المشاهدة", "Playback"))
                }

                Section {
                    Picker(selection: $settings.refreshMinutes) {
                        Text(L.t("مقفول", "Off")).tag(0)
                        Text(L.t("١٥ دقيقة", "15 minutes")).tag(15)
                        Text(L.t("٣٠ دقيقة", "30 minutes")).tag(30)
                        Text(L.t("ساعة", "1 hour")).tag(60)
                        Text(L.t("٣ ساعات", "3 hours")).tag(180)
                        Text(L.t("١٢ ساعة", "12 hours")).tag(720)
                        Text(L.t("يوم", "1 day")).tag(1440)
                        Text(L.t("٣ أيام", "3 days")).tag(4320)
                        Text(L.t("أسبوع", "1 week")).tag(10080)
                    } label: {
                        Text(L.t("حدّث القنوات والأفلام كل", "Refresh channels and films every"))
                    }
                } header: {
                    Text(L.t("التحديث التلقائي", "Automatic refresh"))
                }

                #if os(macOS)
                Section {
                    HStack {
                        Text(L.t("النسخة", "Version"))
                        Spacer()
                        Text(updater.currentVersion).foregroundStyle(.secondary)
                    }
                    Toggle(isOn: $settings.autoCheckUpdates) {
                        Text(L.t("دوّر على تحديث أول ما أفتح", "Check for updates on launch"))
                    }
                    Button(L.t("دوّر على تحديث", "Check for updates")) {
                        Task { await updater.check() }
                    }
                    Text(updater.message).font(.footnote).foregroundStyle(.secondary)
                    if updater.canInstall {
                        Button(L.t("نزّل وثبّت التحديث", "Download and install the update")) {
                            Task { await updater.install() }
                        }
                    }
                } header: {
                    Text(L.t("تحديث التطبيق", "App update"))
                }
                #endif

                SyncSettings()

                if !store.lastLoad.isEmpty {
                    Section {
                        Text(store.lastLoad)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text(L.t("آخر تحميل للقنوات", "Last catalog load"))
                    }
                }

                Section {
                    Button(L.t("تحديث القنوات والأفلام", "Refresh channels and films now")) {
                        Task { await store.refreshAll() }
                    }
                    if !store.loading.isEmpty { ProgressView() }
                    Button(L.t("مسح سجل المشاهدة", "Clear watch history")) { store.clearHistory() }
                    Button(L.t("تسجيل خروج", "Sign out"), role: .destructive) { confirmLogout = true }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L.t("الإعدادات", "Settings"))
            .task { await store.refreshInfo() }
            .confirmationDialog(LocalizedStringKey(L.t("تسجيل خروج؟", "Sign out?")), isPresented: $confirmLogout) {
                Button(L.t("خروج", "Sign out"), role: .destructive) { store.logout() }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
