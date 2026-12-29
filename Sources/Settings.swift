import SwiftUI

/// The user's own choices, kept between launches.
final class Settings: ObservableObject {
    static let shared = Settings()

    @Published var language: String {
        didSet { UserDefaults.standard.set(language, forKey: "language") }
    }
    @Published var autoplayNext: Bool {
        didSet { UserDefaults.standard.set(autoplayNext, forKey: "autoplayNext") }
    }
    /// Minutes between automatic catalog refreshes. Zero turns it off.
    @Published var refreshMinutes: Int {
        didSet { UserDefaults.standard.set(refreshMinutes, forKey: "refreshMinutes") }
    }
    @Published var autoCheckUpdates: Bool {
        didSet { UserDefaults.standard.set(autoCheckUpdates, forKey: "autoCheckUpdates") }
    }

    private init() {
        let d = UserDefaults.standard
        language = d.string(forKey: "language") ?? "ar"
        autoplayNext = d.object(forKey: "autoplayNext") as? Bool ?? true
        refreshMinutes = d.object(forKey: "refreshMinutes") as? Int ?? 60
        autoCheckUpdates = d.object(forKey: "autoCheckUpdates") as? Bool ?? true
    }
}
