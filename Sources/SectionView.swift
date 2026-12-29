import SwiftUI

enum Filter: Hashable {
    case all, favorites, recent
    case category(MediaCategory)
    var title: String {
        switch self {
        case .all: return L.t("الكل", "All")
        case .favorites: return L.t("المفضلة", "Favourites")
        case .recent: return L.t("أُضيف حديثاً", "Recently added")
        case .category(let c): return c.name
        }
    }
}

struct SectionView: View {
    @EnvironmentObject var store: Store
    let kind: Kind
    @State private var search = ""

    private var library: Library { store.libraries[kind] ?? Library() }

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                content
            }
            .navigationTitle(kind.title)
            .searchable(text: $search)
            .navigationDestination(for: MediaItem.self) { DetailsView(item: $0) }
            .navigationDestination(for: Filter.self) { ItemGrid(kind: kind, filter: $0) }
            .toolbar {
                Button { Task { await store.load(kind, force: true) } } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .task(id: store.account?.username) { await store.load(kind) }
    }

    @ViewBuilder
    private var content: some View {
        if !search.isEmpty {
            Grid2(items: library.items.filter { $0.name.localizedCaseInsensitiveContains(search) })
        } else if library.items.isEmpty {
            if store.loading.contains(kind) {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label(L.t("مفيش محتوى", "Nothing here yet"), systemImage: kind.icon)
                } description: {
                    Text(store.errors[kind] ?? "")
                } actions: {
                    Button(L.t("حاول تاني", "Try again")) { Task { await store.load(kind, force: true) } }
                }
            }
        } else {
            categoryList
        }
    }

    private var categoryList: some View {
        let counts = Dictionary(grouping: library.items, by: { $0.categoryID }).mapValues { $0.count }
        return ScrollView {
            LazyVStack(spacing: 10) {
                row(.all, "square.grid.2x2.fill", library.items.count)
                row(.favorites, "heart.fill", store.favorites.filter { $0.kind == kind }.count)
                if kind != .live { row(.recent, "clock.fill", nil) }
                ForEach(library.categories) { category in
                    row(.category(category), "folder.fill", counts[category.id] ?? 0)
                }
            }
            .padding()
        }
    }

    private func row(_ filter: Filter, _ icon: String, _ count: Int?) -> some View {
        NavigationLink(value: filter) {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 28)
                Text(filter.title).lineLimit(2)
                Spacer()
                if let count { Text("\(count)").font(.caption).foregroundStyle(.secondary) }
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            .contentShape(Rectangle())
            .card()
        }
        .buttonStyle(.plain)
    }
}

struct ItemGrid: View {
    @EnvironmentObject var store: Store
    let kind: Kind
    let filter: Filter
    @State private var search = ""

    private var items: [MediaItem] {
        let all = store.libraries[kind]?.items ?? []
        var list: [MediaItem]
        switch filter {
        case .all: list = all
        case .favorites: list = store.favorites.filter { $0.kind == kind }
        case .recent: list = Array(all.sorted { $0.added > $1.added }.prefix(150))
        case .category(let c): list = all.filter { $0.categoryID == c.id }
        }
        if !search.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(search) } }
        return list
    }

    var body: some View {
        ZStack {
            Backdrop()
            Grid2(items: items)
        }
        .navigationTitle(filter.title)
        .inlineTitle()
        .searchable(text: $search)
    }
}

struct Grid2: View {
    let items: [MediaItem]

    var body: some View {
        if items.isEmpty {
            ContentUnavailableView {
                Label(L.t("مفيش نتايج", "No results"), systemImage: "magnifyingglass")
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 105, maximum: 170), spacing: 12)], spacing: 16) {
                    ForEach(items) { item in
                        ItemLink(item: item, queue: item.kind == .live ? items : []) { Poster(item: item) }
                    }
                }
                .padding()
            }
        }
    }
}
