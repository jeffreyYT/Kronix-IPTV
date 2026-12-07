import SwiftUI

// MARK: - Navigatie op Home

enum HomeRoute: Hashable {
    case myList
    case newPopular
    case category(String, series: Bool)
}

/// Gedeelde tab-keuze, zodat knoppen op Home naar Films of Series kunnen springen.
final class AppRouter: ObservableObject {
    @Published var tab = 0
}

private struct ShowInfoKey: EnvironmentKey {
    static let defaultValue: (HomeItem) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Opent het "Meer info"-venster voor een titel.
    var showInfo: (HomeItem) -> Void {
        get { self[ShowInfoKey.self] }
        set { self[ShowInfoKey.self] = newValue }
    }
}

extension HomeItem {
    var favoriteKey: String {
        switch self {
        case .movie(let m): return m.url
        case .series(let s): return "series:" + s.id
        }
    }

    var year: Int? {
        switch self {
        case .movie(let m): return m.year
        case .series(let s): return SortInfo.year(s.name)
        }
    }

    var group: String {
        switch self {
        case .movie(let m): return m.group
        case .series(let s): return s.group
        }
    }

    var isSeries: Bool {
        if case .series = self { return true }
        return false
    }

    var isCollection: Bool {
        if case .series(let s) = self { return s.isCollection }
        return false
    }

    /// Aantal versies van een film (1 als er geen extra versies zijn).
    var versionCount: Int {
        if case .movie(let m) = self { return (m.versions?.count ?? 0) + 1 }
        return 1
    }

    var kindLabel: String {
        switch self {
        case .movie: return "FILM"
        case .series(let s): return s.isCollection ? "REEKS" : "SERIE"
        }
    }

    var meta: String {
        var parts: [String] = []
        if let y = year { parts.append(String(y)) }
        switch self {
        case .movie(let m):
            if let v = m.versions, !v.isEmpty { parts.append("\(v.count + 1) versies") }
        case .series(let s):
            let n = s.seasonNumbers.count
            if s.isCollection {
                parts.append(n == 1 ? "1 onderdeel" : "\(n) onderdelen")
            } else {
                parts.append(n == 1 ? "1 seizoen" : "\(n) seizoenen")
            }
        }
        parts.append(group)
        return parts.joined(separator: " · ")
    }
}

extension PlaybackCoordinator {
    func play(_ item: HomeItem, userData: UserDataStore) {
        Haptics.press()
        switch item {
        case .movie(let m):
            play(m)
        case .series(let s):
            if let next = SeriesDetailView.nextUp(in: s, userData: userData) {
                play(next.entry)
            } else if let first = s.allEpisodes.first {
                play(first)
            }
        }
    }
}

/// Poster die naar de detailpagina gaat, met "Meer info" en Mijn lijst onder lang indrukken.
struct HomePoster: View {
    let item: HomeItem
    let zoom: Namespace.ID
    var width: CGFloat? = 116
    var progress: Double? = nil
    var caption: String? = nil
    var onRemove: ((HomeItem) -> Void)? = nil
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var downloadIndex: DownloadIndex
    @Environment(\.showInfo) private var showInfo

    var body: some View {
        Group {
            switch item {
            case .movie(let m):
                NavigationLink(value: m) {
                    PosterCard(title: m.name, imageURL: m.logo, progress: progress,
                               downloaded: downloadIndex.isDownloaded(m), caption: caption)
                        .frame(width: width)
                        .zoomSource(item.id, in: zoom)
                }
            case .series(let s):
                NavigationLink(value: s) {
                    PosterCard(title: s.name, imageURL: s.poster, progress: progress, caption: caption)
                        .frame(width: width)
                        .zoomSource(item.id, in: zoom)
                }
            }
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button { showInfo(item) } label: { Label("Meer info", systemImage: "info.circle") }
            Button {
                userData.toggleFavorite(item.favoriteKey)
            } label: {
                if userData.isFavorite(item.favoriteKey) {
                    Label("Uit Mijn lijst", systemImage: "checkmark")
                } else {
                    Label("Aan Mijn lijst toevoegen", systemImage: "plus")
                }
            }
            if let onRemove {
                Button(role: .destructive) { onRemove(item) } label: {
                    Label("Verwijderen uit rij", systemImage: "xmark.circle")
                }
            }
        }
    }
}

// MARK: - Knoppen bovenin (zoals Netflix)

struct HomeChipsBar: View {
    @EnvironmentObject private var router: AppRouter
    @State private var showCategories = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Series") { router.tab = 3 }
                chip("Films") { router.tab = 2 }
                NavigationLink(value: HomeRoute.myList) { chipLabel("Mijn lijst") }
                    .buttonStyle(PressableStyle(scale: 0.95))
                NavigationLink(value: HomeRoute.newPopular) { chipLabel("Nieuw & populair") }
                    .buttonStyle(PressableStyle(scale: 0.95))
                Button {
                    Haptics.selection()
                    showCategories = true
                } label: {
                    HStack(spacing: 5) {
                        Text("Categorieën")
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                    }
                    .modifier(ChipStyle())
                }
                .buttonStyle(PressableStyle(scale: 0.95))
            }
            .padding(.horizontal)
        }
        .sheet(isPresented: $showCategories) { CategoriesSheet() }
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            chipLabel(title)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
    }

    private func chipLabel(_ title: String) -> some View {
        Text(title).modifier(ChipStyle())
    }
}

private struct ChipStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1))
            .foregroundStyle(.white)
            .contentShape(Capsule())
    }
}

/// Netflix-achtig volledig scherm met alle categorieën.
struct CategoriesSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var showSeries = false

    var body: some View {
        ZStack {
            Theme.background.opacity(0.96).ignoresSafeArea()
            VStack(spacing: 0) {
                Picker("", selection: $showSeries) {
                    Text("Films").tag(false)
                    Text("Series").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 40)
                .padding(.top, 24)

                ScrollView {
                    VStack(spacing: 22) {
                        let groups = showSeries ? library.library.seriesGroups : library.library.movieGroups
                        ForEach(groups, id: \.self) { g in
                            Button {
                                Haptics.tap()
                                dismiss()
                                let series = showSeries
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    NotificationCenter.default.post(name: .kronixOpenCategory, object: nil,
                                                                    userInfo: ["group": g, "series": series])
                                }
                            } label: {
                                Text(g)
                                    .font(.title3.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .multilineTextAlignment(.center)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                    .padding(.bottom, 80)
                }
            }

            VStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title2.weight(.bold))
                        .frame(width: 60, height: 60)
                        .background(Circle().fill(.white))
                        .foregroundStyle(.black)
                }
                .buttonStyle(PressableStyle())
                .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
    }
}

extension Notification.Name {
    static let kronixOpenCategory = Notification.Name("kronixOpenCategory")
}

// MARK: - Billboard

/// Grote uitgelichte titel bovenaan Home, in Kronix-stijl.
struct Billboard: View {
    let item: HomeItem
    let zoom: Namespace.ID
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var userData: UserDataStore
    @Environment(\.showInfo) private var showInfo
    @State private var appeared = false

    var body: some View {
        let fav = userData.isFavorite(item.favoriteKey)
        VStack(spacing: 0) {
            Color.clear
                .aspectRatio(0.72, contentMode: .fit)
                .overlay(RemoteImage(url: item.image, fallbackText: item.title, maxPixel: 1000))
                .overlay {
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.55), .black.opacity(0.92)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 6) {
                        KronixMonogram().frame(width: 18, height: 18)
                        Text(item.kindLabel)
                            .font(.system(size: 11, weight: .heavy))
                            .tracking(3)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(14)
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 12) {
                        Text(item.title)
                            .font(.system(size: 30, weight: .heavy))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                            .shadow(color: .black.opacity(0.6), radius: 8)
                        Text(item.meta)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                        HStack(spacing: 10) {
                            Button {
                                playback.play(item, userData: userData)
                            } label: {
                                Label("Afspelen", systemImage: "play.fill")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .foregroundStyle(.black)
                            }
                            .buttonStyle(PressableStyle())

                            Button {
                                userData.toggleFavorite(item.favoriteKey)
                            } label: {
                                Label("Mijn lijst", systemImage: fav ? "checkmark" : "plus")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(PressableStyle())
                        }
                        Button {
                            Haptics.tap()
                            showInfo(item)
                        } label: {
                            Label("Meer info", systemImage: "info.circle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [Theme.accent2.opacity(0.7), .white.opacity(0.08), Theme.accent.opacity(0.4)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                )
                .shadow(color: Theme.accent.opacity(0.35), radius: 24, y: 10)
                .scaleEffect(appeared ? 1 : 0.96)
                .opacity(appeared ? 1 : 0)
        }
        .padding(.horizontal, 22)
        .animation(.spring(response: 0.3), value: fav)
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { appeared = true }
        }
    }
}

/// Wazige achtergrond in de kleuren van de uitgelichte poster (zoals Netflix op iPhone).
struct BillboardBackdrop: View {
    let url: String?

    var body: some View {
        RemoteImage(url: url, maxPixel: 200)
            .blur(radius: 60)
            .saturation(1.4)
            .opacity(0.55)
            .overlay(LinearGradient(colors: [.clear, Theme.background], startPoint: .center, endPoint: .bottom))
            .clipped()
            .allowsHitTesting(false)
    }
}

// MARK: - Meer info

struct InfoSheet: View {
    @State var item: HomeItem
    let onDetails: (HomeItem) -> Void
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator
    @Environment(\.dismiss) private var dismiss

    private var similar: [HomeItem] {
        let lib = library.library
        switch item {
        case .movie(let m):
            return (lib.moviesByGroup[m.group] ?? []).filter { $0.url != m.url && $0.logo != nil }.prefix(18).map { HomeItem.movie($0) }
        case .series(let s):
            return (lib.seriesByGroup[s.group] ?? []).filter { $0.id != s.id && $0.poster != nil }.prefix(18).map { HomeItem.series($0) }
        }
    }

    private var playLabel: String {
        switch item {
        case .movie(let m):
            if let p = userData.progress(for: m.url), p.fraction > 0.01, !p.isWatched { return "Verder kijken" }
            return "Afspelen"
        case .series(let s):
            if let next = SeriesDetailView.nextUp(in: s, userData: userData) {
                return (next.resume ? "Verder · " : "Afspelen · ") + next.entry.shortEpisodeCode
            }
            return "Afspelen"
        }
    }

    var body: some View {
        let fav = userData.isFavorite(item.favoriteKey)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 14) {
                    Color.clear
                        .frame(width: 104)
                        .aspectRatio(2 / 3, contentMode: .fit)
                        .overlay(RemoteImage(url: item.image, fallbackText: item.title, maxPixel: 420))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 5)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.kindLabel)
                            .font(.system(size: 11, weight: .heavy))
                            .tracking(3)
                            .foregroundStyle(Theme.accent2)
                        Text(item.title)
                            .font(.title2.weight(.heavy))
                            .lineLimit(3)
                        Text(item.meta)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.white.opacity(0.15)))
                    }
                    .foregroundStyle(.white)
                }

                Button {
                    playback.play(item, userData: userData)
                    dismiss()
                } label: {
                    Label(playLabel, systemImage: "play.fill")
                        .lineLimit(1)
                }
                .buttonStyle(PrimaryButtonStyle())

                HStack(spacing: 0) {
                    RoundAction(icon: fav ? "checkmark" : "plus", title: "Mijn lijst") {
                        userData.toggleFavorite(item.favoriteKey)
                    }
                    if !item.isCollection {
                        RoundAction(icon: "play.rectangle", title: "Trailer") {
                            TrailerButton.open(item.title)
                        }
                    }
                    RoundAction(icon: "list.bullet", title: item.isSeries ? "Afleveringen" : "Details") {
                        let target = item
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onDetails(target) }
                    }
                    if item.versionCount > 1 {
                        RoundAction(icon: "square.stack", title: "\(item.versionCount) versies") {
                            let target = item
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onDetails(target) }
                        }
                    }
                }
                .animation(.spring(response: 0.3), value: fav)

                let more = similar
                if !more.isEmpty {
                    Text("Meer zoals dit")
                        .font(.headline)
                        .padding(.top, 4)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(more) { other in
                            Button {
                                Haptics.tap()
                                withAnimation(.easeInOut(duration: 0.25)) { item = other }
                            } label: {
                                Color.clear
                                    .aspectRatio(2 / 3, contentMode: .fit)
                                    .overlay(RemoteImage(url: other.image, fallbackText: other.title, maxPixel: 360))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
            }
            .padding(20)
        }
        .background {
            ZStack {
                Theme.background
                BillboardBackdrop(url: item.image)
            }
            .ignoresSafeArea()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }
}

struct RoundAction: View {
    let icon: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1.5))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }
}

// MARK: - Mijn lijst

struct MyListView: View {
    let zoom: Namespace.ID
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore

    private var items: [HomeItem] {
        let lib = library.library
        var out: [HomeItem] = []
        for fav in userData.favorites {
            if fav.hasPrefix("series:"), let s = lib.seriesByKey[String(fav.dropFirst(7))] {
                out.append(.series(s))
            } else if let m = lib.byURL[fav], m.kind == .movie {
                out.append(.movie(m))
            }
        }
        return out.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        let list = items
        Group {
            if list.isEmpty {
                EmptyStateView(icon: "plus.circle", title: "Je lijst is nog leeg",
                               message: "Tik op \"Mijn lijst\" bij een film of serie om hem hier te bewaren.")
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                        ForEach(list) { item in
                            HomePoster(item: item, zoom: zoom, width: nil)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 110)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Mijn lijst")
        .navigationBarTitleDisplayMode(.large)
    }
}

// MARK: - Nieuw & populair

struct NewPopularView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator
    @Environment(\.showInfo) private var showInfo
    @State private var section = 0

    private var items: [HomeItem] {
        let lib = library.library
        switch section {
        case 0:
            return Array(lib.movies.lazy.filter { $0.logo != nil }.prefix(40).map { HomeItem.movie($0) })
        case 1:
            return Array(lib.series.lazy.filter { $0.poster != nil }.prefix(40).map { HomeItem.series($0) })
        default:
            let wt = WorldTop10.shared.matches(in: lib)
            if wt.films.count + wt.series.count >= 5 {
                return Array((wt.films + wt.series).prefix(10))
            }
            let m = lib.movies.lazy.filter { $0.logo != nil }.prefix(5).map { HomeItem.movie($0) }
            let s = lib.series.lazy.filter { $0.poster != nil && !$0.isCollection }.prefix(5).map { HomeItem.series($0) }
            return Array(zip(m, s).flatMap { [$0, $1] })
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        feedCard(item, rank: section == 2 ? index + 1 : nil)
                    }
                } header: {
                    HStack(spacing: 8) {
                        tab("🍿 Nieuwe films", 0)
                        tab("📺 Nieuwe series", 1)
                        tab("🌍 Top 10", 2)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.background.opacity(0.97))
                }
            }
            .padding(.bottom, 110)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Nieuw & populair")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.easeInOut(duration: 0.25), value: section)
    }

    private func tab(_ title: String, _ n: Int) -> some View {
        Button {
            Haptics.selection()
            section = n
        } label: {
            Text(title)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Capsule().fill(section == n ? Color.white : Color.white.opacity(0.1)))
                .foregroundStyle(section == n ? Color.black : Color.white)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
    }

    private func feedCard(_ item: HomeItem, rank: Int?) -> some View {
        let fav = userData.isFavorite(item.favoriteKey)
        return HStack(alignment: .top, spacing: 12) {
            if let rank {
                Text("\(rank)")
                    .font(.system(size: 34, weight: .black))
                    .foregroundStyle(Theme.accent2)
                    .frame(width: 40)
            }
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    Haptics.tap()
                    showInfo(item)
                } label: {
                    VStack(spacing: 0) {
                        HStack(spacing: 14) {
                            Color.clear
                                .frame(width: 96)
                                .aspectRatio(2 / 3, contentMode: .fit)
                                .overlay(RemoteImage(url: item.image, fallbackText: item.title, maxPixel: 360))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("NIEUW")
                                    .font(.system(size: 10, weight: .heavy))
                                    .tracking(2)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(Theme.gradient, in: Capsule())
                                Text(item.title)
                                    .font(.headline)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                Text(item.meta)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.7))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                    }
                    .background { BillboardBackdrop(url: item.image) }
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .foregroundStyle(.white)

                HStack(spacing: 22) {
                    Spacer()
                    smallAction(fav ? "checkmark" : "plus", "Mijn lijst") { userData.toggleFavorite(item.favoriteKey) }
                    smallAction("info.circle", "Info") { showInfo(item) }
                    smallAction("play.fill", "Afspelen") { playback.play(item, userData: userData) }
                }
                .padding(.trailing, 6)
            }
        }
        .padding(.horizontal)
    }

    private func smallAction(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(title).font(.caption2)
            }
            .foregroundStyle(.white)
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - Categoriepagina

struct CategoryPage: View {
    let group: String
    let series: Bool
    let zoom: Namespace.ID
    @EnvironmentObject private var library: LibraryStore

    private var items: [HomeItem] {
        let lib = library.library
        return series
            ? (lib.seriesByGroup[group] ?? []).map { HomeItem.series($0) }
            : (lib.moviesByGroup[group] ?? []).map { HomeItem.movie($0) }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                ForEach(items) { item in
                    HomePoster(item: item, zoom: zoom, width: nil)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 110)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(group)
        .navigationBarTitleDisplayMode(.large)
    }
}
