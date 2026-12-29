import SwiftUI
#if os(iOS)
import UIKit
import AVFoundation

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientations: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        if UIDevice.current.userInterfaceIdiom == .pad { Self.orientations = .all }
        return true
    }
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientations
    }

    /// Rotates the screen from code, so it works even with the system rotation lock on.
    static func rotate(to mask: UIInterfaceOrientationMask) {
        orientations = mask
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}
#endif

@main
struct FalakApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #endif
    @StateObject private var store = Store()
    @StateObject private var settings = Settings.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(settings)
                .environment(\.layoutDirection, L.direction)
                .environment(\.locale, Locale(identifier: L.code))
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .id(L.code)
                #if os(macOS)
                .frame(minWidth: 900, minHeight: 600)
                #endif
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        #endif
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            if store.account == nil {
                LoginView()
            } else {
                MainView()
            }
            if let video = store.playing {
                PlayerScreen(video: video)
                    .id(video.id)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        #if os(iOS)
        .onChange(of: store.playing == nil) { _, closed in
            let pad = UIDevice.current.userInterfaceIdiom == .pad
            AppDelegate.rotate(to: closed ? (pad ? .all : .portrait) : .landscape)
            UIApplication.shared.isIdleTimerDisabled = !closed
        }
        #endif
        .onChange(of: phase) { _, value in
            if value == .active { Task { await store.afterForeground() } }
        }
        .task {
            #if os(macOS)
            if Settings.shared.autoCheckUpdates { await Updater.shared.check() }
            #endif
        }
    }
}
