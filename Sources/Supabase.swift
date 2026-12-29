import Foundation
import SwiftUI
import Security

/// The project's address and public key. The anon key is public by design; row level
/// security is what keeps each account's rows to itself.
enum SupabaseDefaults {
    static let url = "https://rfmjrljgnepberjowpqo.supabase.co"
    static let anonKey = "sb_publishable_S5eaTkVH-qjw4prmdsn5DA_R_oG38Bi"
}

struct SupabaseConfig: Equatable {
    var url: String
    var anonKey: String

    var clean: SupabaseConfig {
        var link = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while link.hasSuffix("/") { link.removeLast() }
        if !link.lowercased().hasPrefix("http") && !link.isEmpty { link = "https://" + link }
        return SupabaseConfig(url: link,
                              anonKey: anonKey.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    var isUsable: Bool { !clean.url.isEmpty && !clean.anonKey.isEmpty && URL(string: clean.url) != nil }
}

enum SupabaseError: LocalizedError {
    case notConfigured
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return L.t("مزامنة السحابة مش متظبطة", "Cloud sync is not set up")
        case .message(let text):
            return text
        }
    }
}

struct ProgressRow: Codable {
    var user_id: String
    var video_id: String
    var title: String
    var item: MediaItem
    var episode_id: String?
    var episode_ext: String?
    var position: Int
    var duration: Int
    var updated_at: String
}

struct FavoriteRow: Codable {
    var user_id: String
    var item_id: String
    var item: MediaItem
    var created_at: String
}

/// A Supabase project spoken to over its REST API, so the app needs no extra package.
final class Supabase: ObservableObject {
    static let shared = Supabase()

    @Published var config: SupabaseConfig
    @Published var email: String?
    @Published var busy = false

    private var token: String?
    private var userID: String?

    var isConfigured: Bool { config.clean.isUsable }
    var isSignedIn: Bool { token != nil && userID != nil }

    static let iso = ISO8601DateFormatter()
    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// Reads a timestamp the way Postgres writes it, with or without fractions.
    static func date(from text: String) -> Date {
        isoFractional.date(from: text) ?? iso.date(from: text) ?? Date(timeIntervalSince1970: 0)
    }
    private static let keychainService = "com.islam.tv.supabase"
    private static let keychainAccount = "session"

    private struct Session: Codable {
        var token: String
        var refresh: String?
        var userID: String
        var email: String
    }

    private init() {
        let d = UserDefaults.standard
        config = SupabaseConfig(url: d.string(forKey: "supabaseURL") ?? SupabaseDefaults.url,
                                anonKey: d.string(forKey: "supabaseAnon") ?? SupabaseDefaults.anonKey)
        loadSession()
    }

    // MARK: Setup

    func save(_ new: SupabaseConfig) {
        config = new.clean
        UserDefaults.standard.set(config.url, forKey: "supabaseURL")
        UserDefaults.standard.set(config.anonKey, forKey: "supabaseAnon")
    }

    // MARK: Session

    private func loadSession() {
        guard let data = KeychainStore.load(service: Self.keychainService, account: Self.keychainAccount),
              let session = try? JSONDecoder().decode(Session.self, from: data) else { return }
        token = session.token
        userID = session.userID
        email = session.email
    }

    private func store(_ session: Session?) {
        if let session = session, let data = try? JSONEncoder().encode(session) {
            KeychainStore.save(data, service: Self.keychainService, account: Self.keychainAccount)
            token = session.token
            userID = session.userID
            email = session.email
        } else {
            KeychainStore.save(nil, service: Self.keychainService, account: Self.keychainAccount)
            token = nil
            userID = nil
            email = nil
        }
    }

    func signOut() { store(nil) }

    @MainActor
    func signIn(email address: String, password: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["email": address, "password": password])
        let request = try build("/auth/v1/token", method: "POST",
                                items: [URLQueryItem(name: "grant_type", value: "password")],
                                body: body, signed: false)
        let (data, code) = try await send(request)
        guard code < 300 else { throw SupabaseError.message(text(data, code)) }
        try apply(data, fallbackEmail: address)
    }

    @MainActor
    func signUp(email address: String, password: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["email": address, "password": password])
        let request = try build("/auth/v1/signup", method: "POST", body: body, signed: false)
        let (data, code) = try await send(request)
        guard code < 300 else { throw SupabaseError.message(text(data, code)) }
        if (try? apply(data, fallbackEmail: address)) == nil {
            throw SupabaseError.message(L.t("اتعمل الحساب، بس محتاج تأكيد الإيميل الأول.",
                                            "The account was created, but the email needs confirming first."))
        }
    }

    private func apply(_ data: Data, fallbackEmail: String) throws {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = root["access_token"] as? String,
              let user = root["user"] as? [String: Any],
              let id = user["id"] as? String else {
            throw SupabaseError.message(L.t("الرد من السيرفر مش مفهوم", "The server answered something unreadable"))
        }
        store(Session(token: access,
                      refresh: root["refresh_token"] as? String,
                      userID: id,
                      email: (user["email"] as? String) ?? fallbackEmail))
    }

    // MARK: Progress and favourites

    @MainActor
    func push(_ saved: WatchProgress) async {
        guard let uid = userID else { return }
        let row = ProgressRow(user_id: uid, video_id: saved.id, title: saved.title, item: saved.item,
                              episode_id: saved.episodeID, episode_ext: saved.episodeExt,
                              position: saved.position, duration: saved.duration,
                              updated_at: Self.iso.string(from: saved.date))
        _ = try? await upsert("/rest/v1/progress", rows: [row],
                              conflict: "user_id,video_id")
    }

    @MainActor
    func fetchProgress() async -> [ProgressRow] {
        guard isSignedIn else { return [] }
        guard let request = try? build("/rest/v1/progress", items: [URLQueryItem(name: "select", value: "*")]),
              let (data, code) = try? await send(request), code < 300 else { return [] }
        return (try? JSONDecoder().decode([ProgressRow].self, from: data)) ?? []
    }

    @MainActor
    func pushFavorite(_ item: MediaItem) async {
        guard let uid = userID else { return }
        let row = FavoriteRow(user_id: uid, item_id: item.id, item: item,
                              created_at: Self.iso.string(from: Date()))
        _ = try? await upsert("/rest/v1/favorites", rows: [row], conflict: "user_id,item_id")
    }

    @MainActor
    func removeFavorite(_ itemID: String) async {
        guard isSignedIn else { return }
        guard let request = try? build("/rest/v1/favorites", method: "DELETE",
                                       items: [URLQueryItem(name: "item_id", value: "eq." + itemID)]) else { return }
        _ = try? await send(request)
    }

    @MainActor
    func fetchFavorites() async -> [FavoriteRow] {
        guard isSignedIn else { return [] }
        guard let request = try? build("/rest/v1/favorites", items: [URLQueryItem(name: "select", value: "*")]),
              let (data, code) = try? await send(request), code < 300 else { return [] }
        return (try? JSONDecoder().decode([FavoriteRow].self, from: data)) ?? []
    }

    // MARK: Transport

    private func build(_ path: String, method: String = "GET", items: [URLQueryItem] = [],
                       body: Data? = nil, signed: Bool = true) throws -> URLRequest {
        let base = config.clean
        guard base.isUsable, var parts = URLComponents(string: base.url + path) else {
            throw SupabaseError.notConfigured
        }
        if !items.isEmpty { parts.queryItems = items }
        guard let url = parts.url else { throw SupabaseError.notConfigured }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue(base.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if signed, let token = token {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func upsert<T: Encodable>(_ path: String, rows: [T], conflict: String) async throws -> Bool {
        guard isSignedIn else { return false }
        var request = try build(path, method: "POST",
                                items: [URLQueryItem(name: "on_conflict", value: conflict)],
                                body: try JSONEncoder().encode(rows))
        request.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        let (data, code) = try await send(request)
        guard code < 300 else { throw SupabaseError.message(text(data, code)) }
        return true
    }

    private func text(_ data: Data, _ code: Int) -> String {
        if let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for key in ["msg", "message", "error_description", "error"] {
                if let value = root[key] as? String, !value.isEmpty { return value }
            }
        }
        if let raw = String(data: data, encoding: .utf8), !raw.isEmpty, raw.count < 200 { return raw }
        return L.t("السيرفر رد بخطأ (\(code))", "The server answered with an error (\(code))")
    }
}

/// A tiny keychain wrapper, so the sync session is not kept in plain defaults.
enum KeychainStore {
    static func save(_ data: Data?, service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        guard let data = data else { return }
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(service: String, account: String) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        query[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return data
    }
}
