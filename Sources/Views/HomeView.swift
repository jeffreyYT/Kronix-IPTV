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
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var downloadIndex: DownloadIndex
    @Namespace private var zoom

    private var heroItems: [HomeItem] {
        let lib = library.library
        var items: [HomeItem] = []
        for group in lib.movieGroups.prefix(4) {
            if let m = lib.moviesByGroup[group]?.first(where: { $0.logo != nil }) { items.append(.movie(m)) }
        }
        for group in lib.seriesGroups.prefix(3) {
            if let s = lib.seriesByGroup[group]?.first(where: { $0.poster != nil }) { items.append(.series(s)) }
        }
        return Array(items.prefix(6))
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
        NavigationStack {
            Group {
                if library.activePlaylist == nil {
                    NoPlaylistView()
                } else if library.library.isEmpty {
                    EmptyStateView(icon: "sparkles.tv", title: "Nog niets te zien",
                                   message: "Je playlist wordt geladen of bevat geen films en series.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            let hero = heroItems
                            if !hero.isEmpty {
                                HeroCarousel(items: hero, zoom: zoom)
                            }

                            let cont = continueItems
                            if !cont.isEmpty {
                                HomeRow(title: "Verder kijken", items: cont, zoom: zoom, showProgress: true)
                            }

                            let favs = favoriteItems
                            if !favs.isEmpty {
                                HomeRow(title: "Mijn lijst", items: favs, zoom: zoom)
                            }

                            ForEach(library.library.seriesGroups.prefix(6), id: \.self) { group in
                                HomeRow(title: group,
                                        items: (library.library.seriesByGroup[group] ?? []).prefix(20).map { HomeItem.series($0) },
                                        zoom: zoom)
                            }

                            ForEach(library.library.movieGroups.prefix(8), id: \.self) { group in
                                HomeRow(title: group,
                                        items: (library.library.moviesByGroup[group] ?? []).prefix(20).map { HomeItem.movie($0) },
                                        zoom: zoom)
                            }
                        }
                        .padding(.bottom, 110)
                    }
                    .ignoresSafeArea(edges: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Text("KRONIX")
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.gradient)
                        .tracking(2)
                }
                ToolbarItem(placement: .navigationBarTrailing) { ProfileToolbarButton() }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationDestination(for: MediaEntry.self) { MovieDetailView(entry: $0).zoomDestination("m:" + $0.url, in: zoom) }
            .navigationDestination(for: Series.self) { SeriesDetailView(series: $0).zoomDestination("s:" + $0.id, in: zoom) }
        }
    }
}

struct HomeRow: View {
    let title: String
    let items: [HomeItem]
    let zoom: Namespace.ID
    var showProgress = false
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var downloadIndex: DownloadIndex

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        link(for: item)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private func link(for item: HomeItem) -> some View {
        switch item {
        case .movie(let m):
            NavigationLink(value: m) {
                PosterCard(title: m.name, imageURL: m.logo,
                           progress: showProgress ? userData.progress(for: m.url)?.fraction : nil,
                           downloaded: downloadIndex.isDownloaded(m))
                    .frame(width: 116)
                    .zoomSource(item.id, in: zoom)
            }
            .buttonStyle(PressableStyle())
        case .series(let s):
            NavigationLink(value: s) {
                PosterCard(title: s.name, imageURL: s.poster,
                           caption: showProgress ? SeriesDetailView.nextUp(in: s, userData: userData)?.entry.episodeCode : nil)
                    .frame(width: 116)
                    .zoomSource(item.id, in: zoom)
            }
            .buttonStyle(PressableStyle())
        }
    }
}

struct HeroCarousel: View {
    let items: [HomeItem]
    let zoom: Namespace.ID
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var userData: UserDataStore
    @State private var page = 0
    private let timer = Timer.publish(every: 7, on: .main, in: .common).autoconnect()

    var body: some View {
        TabView(selection: $page) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                heroPage(item).tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: 520)
        .onReceive(timer) { _ in
            guard items.count > 1 else { return }
            withAnimation(.easeInOut(duration: 0.6)) { page = (page + 1) % items.count }
        }
    }

    private func heroPage(_ item: HomeItem) -> some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geo in
                RemoteImage(url: item.image, fallbackText: item.title, maxPixel: 1000)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
            LinearGradient(colors: [.black.opacity(0.35), .clear, Theme.background.opacity(0.7), Theme.background],
                           startPoint: .top, endPoint: .bottom)

            VStack(spacing: 14) {
                Text(item.title)
                    .font(.system(size: 30, weight: .heavy))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .shadow(radius: 10)
                HStack(spacing: 12) {
                    Button {
                        play(item)
                    } label: {
                        Label("Afspelen", systemImage: "play.fill")
                            .font(.headline)
                            .padding(.horizontal, 26).padding(.vertical, 12)
                            .background(Color.white, in: Capsule())
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(PressableStyle())

                    infoLink(item)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 44)
        }
    }

    @ViewBuilder
    private func infoLink(_ item: HomeItem) -> some View {
        let label = Label("Info", systemImage: "info.circle")
            .font(.headline)
            .padding(.horizontal, 22).padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .foregroundStyle(.white)
        switch item {
        case .movie(let m):
            NavigationLink(value: m) { label }
                .buttonStyle(PressableStyle())
        case .series(let s):
            NavigationLink(value: s) { label }
                .buttonStyle(PressableStyle())
        }
    }

    private func play(_ item: HomeItem) {
        switch item {
        case .movie(let m):
            playback.play(m)
        case .series(let s):
            if let next = SeriesDetailView.nextUp(in: s, userData: userData) { playback.play(next.entry) }
        }
    }
}
