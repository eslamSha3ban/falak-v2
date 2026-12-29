import SwiftUI

enum Theme {
    static let accent = Color(red: 0.36, green: 0.62, blue: 1.0)
}

struct Backdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.08, green: 0.10, blue: 0.24),
                                Color(red: 0.02, green: 0.02, blue: 0.06),
                                Color(red: 0.13, green: 0.05, blue: 0.20)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

extension View {
    /// Liquid Glass on iOS/macOS 26 when the toolchain has that SDK, and a
    /// frosted material with a light rim everywhere else.
    @ViewBuilder
    func glass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            frosted(shape)
        }
        #else
        frosted(shape)
        #endif
    }

    fileprivate func frosted<S: Shape>(_ shape: S) -> some View {
        self
            .background(.regularMaterial, in: shape)
            .overlay {
                shape.stroke(
                    LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    func card(_ radius: CGFloat = 18) -> some View {
        glass(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }
    }
    @ViewBuilder
    func inlineTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

struct Poster: View {
    @EnvironmentObject var store: Store
    let item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.white.opacity(0.06)
                .aspectRatio(item.kind == .live ? 1.3 : 0.67, contentMode: .fit)
                .overlay {
                    RemoteImage(url: item.image, fill: item.kind != .live,
                                placeholder: item.kind.icon, width: 130)
                        .padding(item.kind == .live ? 10 : 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if store.isFavorite(item) {
                        Image(systemName: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.pink)
                            .padding(5)
                            .background(.black.opacity(0.45), in: Circle())
                            .padding(5)
                    }
                }
            Text(item.name).font(.caption).lineLimit(2, reservesSpace: true)
        }
        .contentShape(Rectangle())
    }
}

struct FavoriteButton: View {
    @EnvironmentObject var store: Store
    let item: MediaItem

    var body: some View {
        Button { store.toggleFavorite(item) } label: {
            Label(store.isFavorite(item) ? "شيل من المفضلة" : "ضيف للمفضلة",
                  systemImage: store.isFavorite(item) ? "heart.fill" : "heart")
        }
    }
}
