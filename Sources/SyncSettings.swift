import SwiftUI

/// Signing in to the sync account. Everything here is optional: the app works
/// without it, and nothing leaves the device until someone signs in.
struct SyncSettings: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var cloud = Supabase.shared

    @State private var email = ""
    @State private var password = ""
    @State private var message = ""
    @State private var showSetup = false
    @State private var url = ""
    @State private var key = ""

    var body: some View {
        Section {
            if cloud.isSignedIn {
                HStack {
                    Text(cloud.email ?? "")
                    Spacer()
                    Text(L.t("متصل", "Connected"))
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                Button(L.t("زامن دلوقتي", "Sync now")) {
                    Task {
                        message = L.t("بيزامن…", "Syncing…")
                        await store.syncWithCloud()
                        message = L.t("خلصت المزامنة", "Synced")
                    }
                }
                Button(L.t("خروج من المزامنة", "Sign out of sync"), role: .destructive) {
                    cloud.signOut()
                    message = ""
                }
            } else {
                TextField(L.t("الإيميل", "Email"), text: $email)
                SecureField(L.t("كلمة السر", "Password"), text: $password)
                HStack(spacing: 12) {
                    Button(L.t("دخول", "Sign in")) { Task { await start(signUp: false) } }
                    Button(L.t("حساب جديد", "Create account")) { Task { await start(signUp: true) } }
                }
                .disabled(cloud.busy || email.isEmpty || password.count < 6)
            }

            if !message.isEmpty {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }

            DisclosureGroup(isExpanded: $showSetup) {
                TextField("Project URL", text: $url)
                TextField("Anon key", text: $key)
                Button(L.t("حفظ", "Save")) {
                    cloud.save(SupabaseConfig(url: url, anonKey: key))
                    message = cloud.isConfigured
                        ? L.t("اتحفظ", "Saved")
                        : L.t("الإعدادات ناقصة", "Those settings are incomplete")
                }
            } label: {
                Text(L.t("إعدادات المشروع", "Project settings"))
            }
        } header: {
            Text(L.t("المزامنة بين الأجهزة", "Sync between devices"))
        } footer: {
            Text(L.t("اختياري: سجّل دخول وتاريخ المشاهدة والمفضلة يمشوا بين الآيفون والماك.",
                     "Optional: sign in and your watch history and favourites follow you between the iPhone and the Mac."))
        }
        .task {
            if url.isEmpty { url = cloud.config.url }
            if key.isEmpty { key = cloud.config.anonKey }
        }
    }

    private func start(signUp: Bool) async {
        message = ""
        do {
            if signUp {
                try await cloud.signUp(email: email, password: password)
            } else {
                try await cloud.signIn(email: email, password: password)
            }
            await store.syncWithCloud()
            message = L.t("اتصلت", "Connected")
        } catch {
            message = error.localizedDescription
        }
    }
}
