import SwiftUI
#if os(macOS)
import AppKit
#endif

struct PlayerScreen: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: Settings
    @Environment(\.scenePhase) private var phase
    let video: Playable

    @StateObject private var model = PlayerModel()
    @State private var controls = true
    @State private var locked = false
    @State private var fill = false
    @State private var scrubbing: Double?
    @State private var programs: [Program] = []
    @State private var hideTask: Task<Void, Never>?
    @State private var portrait = false
    @State private var lastSaved = 0
    @State private var showEpisodes = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                VideoSurface(view: model.surface)
                    .scaleEffect(fill ? fillScale(geo.size) : 1)
                    .allowsHitTesting(false)
                tapAreas
                if model.buffering && !model.failed { ProgressView().controlSize(.large).tint(.white) }
                if model.failed { failure }
            }
            .clipped()
        }
        .ignoresSafeArea()
        .overlay { if controls || model.failed { controlsLayer } }
        .environment(\.layoutDirection, .leftToRight)
        #if os(iOS)
        .statusBarHidden(!controls)
        .persistentSystemOverlays(.hidden)
        #endif
        .onAppear(perform: begin)
        .onDisappear(perform: end)
        .onChange(of: model.position) { _, value in
            if abs(value - lastSaved) > 5_000 { save() }
        }
        .onChange(of: model.ended) { _, done in
            if done && !model.isScrubbing { finished() }
        }
        .onChange(of: phase) { _, value in if value != .active { save() } }
        .task { await loadGuide() }
        .sheet(isPresented: $showEpisodes) { episodeSheet }
    }

    @ViewBuilder
    private var episodeSheet: some View {
        if video.item.kind == .series {
            EpisodePicker(series: video.item, currentID: video.episodeID)
                .environmentObject(store)
                .environmentObject(settings)
        } else {
            Color.clear
        }
    }

    private var hasQueue: Bool { store.queue.count > 1 }
    private var isSeries: Bool { video.item.kind == .series }

    private func fillScale(_ area: CGSize) -> CGFloat {
        let v = model.videoSize
        guard v.width > 0, v.height > 0, area.width > 0, area.height > 0 else { return 1 }
        let a = area.width / area.height, b = v.width / v.height
        return max(a / b, b / a)
    }

    private var tapAreas: some View {
        HStack(spacing: 0) {
            tapArea(seconds: -10)
            tapArea(seconds: 10)
        }
    }
    private func tapArea(seconds: Int) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if !locked && !video.isLive { model.skip(seconds) } }
            .onTapGesture { toggleControls() }
    }

    private var failure: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle)
            Text(L.t("مش قادر أشغّل الفيديو ده", "I can't play this video"))
            Button(L.t("حاول تاني", "Try again")) { model.retry() }.buttonStyle(.borderedProminent)
        }
        .padding(24)
        .card()
    }

    @ViewBuilder
    private var controlsLayer: some View {
        if locked {
            VStack {
                Spacer()
                circle("lock.fill") { locked = false; scheduleHide() }
            }
            .padding()
        } else {
            VStack {
                topBar
                Spacer()
                if !model.failed { centerButtons }
                Spacer()
                bottomBar
            }
            .padding()
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            circle("xmark") { close() }
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title).font(.headline).lineLimit(1)
                if let now = programs.first {
                    Text(L.t("دلوقتي: ", "Now: ") + now.title).font(.caption).lineLimit(1)
                }
                if programs.count > 1 {
                    Text(L.t("بعده: ", "Next: ") + programs[1].title)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .card(14)
            Spacer()
            if isSeries {
                circle("list.bullet") { showEpisodes = true }
            }
            circle(store.isFavorite(video.item) ? "heart.fill" : "heart") { store.toggleFavorite(video.item) }
            tracksMenu
            circle(fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") { fill.toggle() }
            #if os(iOS)
            circle("rotate.right") {
                portrait.toggle()
                AppDelegate.rotate(to: portrait ? .portrait : .landscape)
            }
            circle("lock.open") { locked = true; scheduleHide() }
            #else
            circle("arrow.up.left.and.arrow.down.right") { WindowChrome.toggleFullScreen() }
            #endif
        }
    }

    private var tracksMenu: some View {
        Menu {
            if isSeries {
                Button(L.t("حلقات المسلسل", "Episodes")) { showEpisodes = true }
            }
            Menu {
                ForEach(model.audioTracks) { track in
                    Button(track.name) { model.selectAudio(track.id) }
                }
            } label: {
                Text(L.t("الصوت", "Audio"))
            }
            Menu {
                ForEach(model.subtitleTracks) { track in
                    Button(track.name) { model.selectSubtitle(track.id) }
                }
            } label: {
                Text(L.t("الترجمة", "Subtitles"))
            }
            if !video.isLive {
                Menu {
                    ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { value in
                        Button(String(format: "%gx", Double(value)) + (value == model.rate ? " ✓" : "")) { model.setRate(value) }
                    }
                } label: {
                    Text(L.t("السرعة", "Speed"))
                }
                Button(settings.autoplayNext
                       ? L.t("إيقاف تشغيل الحلقة اللي بعدها", "Turn off autoplay")
                       : L.t("تشغيل الحلقة اللي بعدها تلقائيًا", "Autoplay the next episode")) {
                    settings.autoplayNext.toggle()
                }
            }
        } label: {
            Image(systemName: "captions.bubble").frame(width: 40, height: 40).glass(Circle(), interactive: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var centerButtons: some View {
        HStack(spacing: 36) {
            if hasQueue { circle("backward.end.fill", size: 52) { store.step(-1) } }
            if !video.isLive { circle("gobackward.10", size: 56) { model.skip(-10) } }
            circle(model.isPlaying ? "pause.fill" : "play.fill", size: 72) { model.toggle() }
            if !video.isLive { circle("goforward.10", size: 56) { model.skip(10) } }
            if hasQueue { circle("forward.end.fill", size: 52) { store.step(1) } }
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        if video.isLive {
            Label(L.t("مباشر", "Live"), systemImage: "dot.radiowaves.left.and.right")
                .font(.caption.bold()).foregroundStyle(.red)
                .padding(.horizontal, 14).padding(.vertical, 8).card(20)
        } else if model.duration > 0 {
            HStack(spacing: 12) {
                Text(clock(Int(scrubbing ?? Double(min(model.position, model.duration)))))
                Slider(value: Binding(get: { scrubbing ?? Double(min(model.position, model.duration)) },
                                      set: { scrubbing = $0 }),
                       in: 0...Double(model.duration)) { editing in
                    model.isScrubbing = editing
                    if editing {
                        hideTask?.cancel()
                    } else {
                        if let target = scrubbing { model.seek(to: Int(target)) }
                        scrubbing = nil
                        model.isScrubbing = false
                        scheduleHide()
                    }
                }
                Text(clock(model.duration))
            }
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 16).padding(.vertical, 8)
            .card(24)
        }
    }

    private func circle(_ icon: String, size: CGFloat = 40, action: @escaping () -> Void) -> some View {
        Button {
            action()
            scheduleHide()
        } label: {
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(Circle())
                .glass(Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut(icon))
    }

    private func shortcut(_ icon: String) -> KeyboardShortcut? {
        switch icon {
        case "xmark": return .cancelAction
        case "play.fill", "pause.fill": return KeyboardShortcut(.space, modifiers: [])
        case "gobackward.10": return KeyboardShortcut(.leftArrow, modifiers: [])
        case "goforward.10": return KeyboardShortcut(.rightArrow, modifiers: [])
        default: return nil
        }
    }

    private func clock(_ ms: Int) -> String {
        let s = ms / 1000
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%02d:%02d", s / 60, s % 60)
    }

    private func toggleControls() {
        withAnimation { controls.toggle() }
        if controls { scheduleHide() }
    }
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled && model.isPlaying { withAnimation { controls = false } }
        }
    }

    private func begin() {
        let saved = store.progress[video.id]
        let resumeAt = (saved?.finished ?? true) ? 0 : saved?.position ?? 0
        model.start(urls: video.urls, isLive: video.isLive, resumeAt: resumeAt)
        scheduleHide()
        #if os(macOS)
        WindowChrome.hideBars()
        #endif
    }
    private func save() {
        lastSaved = model.position
        store.record(video, position: model.position, duration: model.duration)
    }
    private func end() {
        save()
        hideTask?.cancel()
        model.stop()
        #if os(macOS)
        WindowChrome.showBars()
        #endif
    }
    private func close() { store.playing = nil }

    private var nextEpisodeExists: Bool {
        guard video.episodeID != nil else { return false }
        guard let i = store.queue.firstIndex(where: { $0.id == video.id }) else { return false }
        return i + 1 < store.queue.count
    }

    /// Marks the video watched, then plays the next episode if the user wants that.
    private func finished() {
        store.record(video, position: model.duration, duration: model.duration)
        model.position = model.duration
        if nextEpisodeExists && settings.autoplayNext {
            store.step(1)
        } else {
            close()
        }
    }

    private func loadGuide() async {
        guard video.isLive, let api = store.api else { return }
        programs = (try? await api.epg(video.item.streamID))?.filter { $0.end > Date() } ?? []
    }
}

// MARK: - Episode picker

/// The whole series, so an episode can be picked from inside the player.
struct EpisodePicker: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let series: MediaItem
    let currentID: String?

    @State private var episodes: [Episode] = []
    @State private var season = 0
    @State private var loading = true
    @State private var error = ""

    private var seasons: [Int] { Array(Set(episodes.map { $0.season })).sorted() }

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if seasons.count > 1 { seasonRow }
                        if !episodes.isEmpty {
                            ForEach(episodes.filter { $0.season == season }) { episode in
                                Button { play(episode) } label: { row(episode) }
                                    .buttonStyle(.plain)
                            }
                        } else if loading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(40)
                        } else {
                            Text(error.isEmpty
                                 ? L.t("مفيش حلقات متاحة للمسلسل ده", "No episodes are available for this series")
                                 : error)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(20)
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle(series.name)
            .inlineTitle()
            .toolbar {
                Button(L.t("إغلاق", "Close")) { dismiss() }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
        .task { await load() }
    }

    private var seasonRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(seasons, id: \.self) { number in
                    Button(L.t("الموسم \(number)", "Season \(number)")) { season = number }
                        .buttonStyle(.bordered)
                        .tint(number == season ? Theme.accent : .gray)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func row(_ episode: Episode) -> some View {
        let isCurrent = episode.id == currentID
        return HStack(spacing: 12) {
            Color.white.opacity(0.06)
                .frame(width: 110, height: 66)
                .overlay { RemoteImage(url: episode.image, placeholder: "play.fill", width: 110) }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(L.t("الحلقة \(episode.number)", "Episode \(episode.number)")).bold()
                Text(episode.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if isCurrent {
                Image(systemName: "waveform").foregroundStyle(Theme.accent)
            }
        }
        .padding(10)
        .contentShape(Rectangle())
        .card(14)
    }

    private func play(_ episode: Episode) {
        guard let video = store.playable(episode, of: series) else { return }
        store.play(video, queue: episodes.compactMap { store.playable($0, of: series) })
        dismiss()
    }

    private func load() async {
        guard let api = store.api else {
            error = L.t("مش متصل بالسيرفر", "Not connected to the server")
            loading = false
            return
        }
        do {
            let result = try await api.series(series.streamID)
            episodes = result.1
            let current = episodes.first { $0.id == currentID }
            season = current?.season ?? seasons.first ?? 0
            if episodes.isEmpty {
                error = L.t("السيرفر رجّع المسلسل من غير حلقات", "The server returned this series without episodes")
            }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}
