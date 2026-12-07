import SwiftUI

enum HomeItem: Identifiable, Hashable {
    case movie(MediaEntry)
    case series(Series)

    var id: String {
        switch self {
        case .movie(let m): return "m:" + m.url
        case .series(let s): return "s:" + s.id
        }
    }

    var title: String {
        switch self {
        case .movie(let m): return m.name
        case .series(let s): return s.name
        }
    }

    var image: String? {
        switch self {
        case .movie(let m): return m.logo
        case .series(let s): return s.poster
        }
    }
}

struct HomeView: View {
    @ObservedObject private var world = WorldTop10.shared
    @ObservedObject private var prefs = LocalPrefs.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var downloadIndex: DownloadIndex
    @EnvironmentObject private var profiles: ProfileStore
    @Namespace private var zoom
    @State private var path = NavigationPath()
    @State private var info: HomeItem?

    /// Eén uitgelichte titel per dag (wisselt dagelijks, blijft binnen de dag gelijk).
    private var billboardItem: HomeItem? {
        let list = heroItems
        guard !list.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        return list[day % list.count]
    }

    /// Top 10 vandaag: de nieuwste titels met poster, films en series door elkaar.
    private var topTen: [HomeItem] {
        let lib = library.library
        let movies = lib.movies.lazy.filter { $0.logo != nil }.prefix(6).map { HomeItem.movie($0) }
        let series = lib.series.lazy.filter { $0.poster != nil && !$0.isCollection }.prefix(6).map { HomeItem.series($0) }
        var out: [HomeItem] = []
        var mi = movies.makeIterator(), si = series.makeIterator()
        while out.count < 10 {
            var added = false
            if let m = mi.next() { out.append(m); added = true }
            if out.count < 10, let s = si.next() { out.append(s); added = true }
            if !added { break }
        }
        return out
    }

    /// "Omdat je … keek": meer uit dezelfde categorie als het laatst bekeken item.
    private var becauseYouWatched: (title: String, items: [HomeItem])? {
        let lib = library.library
        guard let last = userData.progress.max(by: { $0.value.updated < $1.value.updated }),
              let e = lib.byURL[last.key] else { return nil }
        if e.kind == .movie {
            let items = (lib.moviesByGroup[e.group] ?? []).filter { $0.url != e.url }.prefix(20).map { HomeItem.movie($0) }
            return items.count >= 3 ? (e.name, items) : nil
        }
        guard e.kind == .episode, let key = e.seriesKey, let s = lib.seriesByKey[key] else { return nil }
        let items = (lib.seriesByGroup[s.group] ?? []).filter { $0.id != s.id }.prefix(20).map { HomeItem.series($0) }
        return items.count >= 3 ? (s.name, items) : nil
    }

    private func removeFromContinue(_ item: HomeItem) {
        withAnimation(kronixSpring) {
            switch item {
            case .movie(let m):
                userData.removeFromContinue([m.url])
            case .series(let s):
                userData.removeFromContinue(s.allEpisodes.map(\.url))
            }
        }
    }

    private var heroItems: [HomeItem] {
        let lib = library.library
        var items: [HomeItem] = []
        items += Array(lib.movies.lazy.filter { $0.logo != nil }.prefix(8)).map { HomeItem.movie($0) }
        items += Array(lib.series.lazy.filter { $0.poster != nil && !$0.isCollection }.prefix(6)).map { HomeItem.series($0) }
        return items
    }

    private var continueItems: [HomeItem] {
        var seenSeries = Set<String>()
        var result: [HomeItem] = []
        let recent = userData.progress
            .filter { !$0.value.isWatched && $0.value.fraction > 0.01 }
            .sorted { $0.value.updated > $1.value.updated }
        for (url, _) in recent {
            guard let e = library.library.byURL[url] else { continue }
            if e.kind == .movie {
                result.append(.movie(e))
            } else if e.kind == .episode, let key = e.seriesKey, !seenSeries.contains(key),
                      let s = library.library.seriesByKey[key] {
                seenSeries.insert(key)
                result.append(.series(s))
            }
            if result.count >= 20 { break }
        }
        return result
    }

    private var favoriteItems: [HomeItem] {
        let lib = library.library
        var items: [HomeItem] = []
        for fav in userData.favorites {
            if fav.hasPrefix("series:"), let s = lib.seriesByKey[String(fav.dropFirst(7))] {
                items.append(.series(s))
            } else if let m = lib.byURL[fav], m.kind == .movie {
                items.append(.movie(m))
            }
        }
        return items.sorted { $0.title < $1.title }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.activePlaylist == nil {
                    NoPlaylistView()
                } else if library.library.isEmpty && library.isProcessing {
                    LibraryLoadingView()
                } else if library.library.isEmpty {
                    EmptyStateView(icon: "sparkles.tv", title: "Nog niets te zien",
                                   message: "Je playlist wordt geladen of bevat geen films en series.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            let bb = billboardItem
                            VStack(spacing: 16) {
                                HomeChipsBar()
                                if let bb {
                                    Billboard(item: bb, zoom: zoom)
                                }
                            }
                            .padding(.top, 4)

                            let cont = continueItems
                            if !cont.isEmpty {
                                HomeRow(title: "Verder kijken voor \(profiles.active?.name ?? "jou")", items: cont, zoom: zoom,
                                        showProgress: true, onRemove: removeFromContinue)
                            }

                            CatchUpRow()

                            let wt = world.matches(in: library.library)
                            if wt.films.count >= 3 {
                                TopTenRow(title: "Top 10 films wereldwijd", items: wt.films, zoom: zoom)
                            } else {
                                let top = topTen
                                if top.count >= 5 {
                                    TopTenRow(title: "Top 10 nieuwste titels", items: top, zoom: zoom)
                                }
                            }
                            if wt.series.count >= 3 {
                                TopTenRow(title: "Top 10 series wereldwijd", items: wt.series, zoom: zoom)
                            }

                            if let because = becauseYouWatched {
                                HomeRow(title: "Omdat je \(because.title) keek", items: because.items, zoom: zoom)
                            }

                            let favs = favoriteItems
                            if !favs.isEmpty {
                                HomeRow(title: "Mijn lijst", items: favs, zoom: zoom)
                            }

                            if !library.library.movies.isEmpty {
                                HomeRow(title: "Nieuwe films",
                                        items: library.library.movies.prefix(20).map { HomeItem.movie($0) },
                                        zoom: zoom)
                            }
                            if !library.library.series.isEmpty {
                                HomeRow(title: "Nieuwe afleveringen",
                                        items: library.library.series.prefix(20).map { HomeItem.series($0) },
                                        zoom: zoom)
                            }

                            ForEach(prefs.visible(library.library.seriesGroups, "s").prefix(6), id: \.self) { group in
                                HomeRow(title: group,
                                        items: (library.library.seriesByGroup[group] ?? []).prefix(20).map { HomeItem.series($0) },
                                        zoom: zoom)
                            }

                            ForEach(prefs.visible(library.library.movieGroups, "m").prefix(8), id: \.self) { group in
                                HomeRow(title: group,
                                        items: (library.library.moviesByGroup[group] ?? []).prefix(20).map { HomeItem.movie($0) },
                                        zoom: zoom)
                            }
                        }
                        .padding(.bottom, 110)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack(alignment: .top) {
                    Theme.background
                    if !library.library.isEmpty, let bb = billboardItem {
                        BillboardBackdrop(url: bb.image)
                            .frame(height: 620)
                            .id(bb.id)
                    }
                }
                .ignoresSafeArea()
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    KronixToolbarLogo()
                }
                ToolbarItem(placement: .navigationBarTrailing) { ProfileToolbarButton() }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationDestination(for: MediaEntry.self) { MovieDetailView(entry: $0).zoomDestination("m:" + $0.url, in: zoom) }
            .navigationDestination(for: Series.self) { SeriesDetailView(series: $0).zoomDestination("s:" + $0.id, in: zoom) }
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .myList: MyListView(zoom: zoom)
                case .newPopular: NewPopularView()
                case .category(let g, let series): CategoryPage(group: g, series: series, zoom: zoom)
                }
            }
        }
        .environment(\.showInfo) { item in info = item }
        .onAppear {
            WorldTop10.shared.refreshIfNeeded()
            prefs.use(profile: profiles.activeID)
        }
        .sheet(item: $info) { item in
            InfoSheet(item: item) { target in
                switch target {
                case .movie(let m): path.append(m)
                case .series(let s): path.append(s)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .kronixOpenCategory)) { note in
            guard let g = note.userInfo?["group"] as? String else { return }
            let series = note.userInfo?["series"] as? Bool ?? false
            path.append(HomeRoute.category(g, series: series))
        }
    }
}

struct HomeRow: View {
    let title: String
    let items: [HomeItem]
    let zoom: Namespace.ID
    var showProgress = false
    var onRemove: ((HomeItem) -> Void)? = nil
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var downloadIndex: DownloadIndex

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(items) { item in
                        HomePoster(item: item, zoom: zoom, width: 112,
                                   progress: showProgress ? progress(for: item) : nil,
                                   caption: showProgress ? caption(for: item) : nil,
                                   onRemove: onRemove)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func progress(for item: HomeItem) -> Double? {
        if case .movie(let m) = item { return userData.progress(for: m.url)?.fraction }
        return nil
    }

    private func caption(for item: HomeItem) -> String? {
        if case .series(let s) = item { return SeriesDetailView.nextUp(in: s, userData: userData)?.entry.shortEpisodeCode }
        return nil
    }
}

/// Netflix-achtige Top 10 met grote cijfers naast de posters.
struct TopTenRow: View {
    var title = "Top 10 vandaag"
    let items: [HomeItem]
    let zoom: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        HStack(alignment: .bottom, spacing: -14) {
                            Text("\(index + 1)")
                                .font(.system(size: 118, weight: .black))
                                .tracking(-6)
                                .foregroundStyle(LinearGradient(colors: [Theme.accent2.opacity(0.95), Theme.accent.opacity(0.25)],
                                                                startPoint: .top, endPoint: .bottom))
                                .shadow(color: .black.opacity(0.6), radius: 4, x: 3, y: 0)
                                .frame(width: index == 9 ? 118 : 70, alignment: .trailing)
                                .offset(y: 16)
                            link(item)
                                .zIndex(1)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func link(_ item: HomeItem) -> some View {
        HomePoster(item: item, zoom: zoom, width: 104)
    }
}



/// "Gemist? Kijk het terug": recent afgelopen programma's van je favoriete en laatst bekeken zenders.
struct CatchUpRow: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator
    @ObservedObject private var prefs = LocalPrefs.shared
    @State private var items: [(MediaEntry, EPGProgram)] = []
    @State private var loadedKey = ""

    private var channels: [MediaEntry] {
        let lib = library.library
        var seen = Set<String>()
        var out: [MediaEntry] = []
        for u in prefs.recent { if let c = lib.byURL[u], seen.insert(u).inserted { out.append(c) } }
        for c in lib.live where userData.isFavorite(c.url) && seen.insert(c.url).inserted { out.append(c) }
        return Array(out.prefix(8))
    }

    var body: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Gemist? Kijk het terug")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) {
                            ForEach(items, id: \.1.id) { pair in
                                Button {
                                    if let e = XtreamService.catchUpEntry(channel: pair.0, program: pair.1) {
                                        Haptics.press()
                                        playback.play(e)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        RemoteImage(url: pair.0.logo, contentMode: .fit, fallbackText: pair.0.name, maxPixel: 120)
                                            .frame(width: 46, height: 32)
                                            .padding(3)
                                            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pair.1.title)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(1)
                                            Text("\(pair.0.name) · \(XtreamService.dayLabel(pair.1.start)) \(XtreamService.time(pair.1.start))")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 160, alignment: .leading)
                                        Image(systemName: "gobackward")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(Theme.accent2)
                                    }
                                    .padding(10)
                                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(PressableStyle())
                                .foregroundStyle(.white)
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
        }
        .task(id: channels.map(\.url).joined(separator: "|")) {
            let chans = channels
            let key = chans.map(\.url).joined(separator: "|")
            guard !chans.isEmpty, key != loadedKey else { return }
            var found: [(MediaEntry, EPGProgram)] = []
            let cutoff = Date().addingTimeInterval(-30 * 3600)
            for c in chans {
                let progs = await XtreamService.shared.dayGuide(c.url)
                for p in progs where p.archiveURL != nil && p.end > cutoff && p.end.timeIntervalSince(p.start) >= 900 {
                    found.append((c, p))
                }
            }
            found.sort { $0.1.end > $1.1.end }
            items = Array(found.prefix(24))
            loadedKey = key
        }
    }
}
