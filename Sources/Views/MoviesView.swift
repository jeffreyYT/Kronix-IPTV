import SwiftUI

struct MoviesView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var downloadIndex: DownloadIndex
    @State private var category: String?
    @State private var search = ""
    @State private var query = ""
    @State private var showGenres = false
    @AppStorage("sort.movies.az") private var sortAZ = false
    @Namespace private var zoom

    private var movies: [MediaEntry] {
        let base = sortAZ ? library.library.moviesAZ : library.library.movies
        var list: [MediaEntry]
        if category == CategoryChips.favorites {
            list = base.filter { userData.isFavorite($0.url) }
        } else if let c = category {
            list = sortAZ ? base.filter { $0.group == c } : (library.library.moviesByGroup[c] ?? [])
        } else {
            list = base
        }
        if !query.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        return list
    }

    private var continueWatching: [MediaEntry] {
        userData.progress
            .filter { !$0.value.isWatched && $0.value.fraction > 0.01 }
            .sorted { $0.value.updated > $1.value.updated }
            .compactMap { library.library.byURL[$0.key] }
            .filter { $0.kind == .movie }
            .prefix(20)
            .map { $0 }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.activePlaylist == nil {
                    NoPlaylistView()
                } else if library.library.movies.isEmpty && library.isProcessing {
                    LibraryLoadingView()
                } else if library.library.movies.isEmpty {
                    EmptyStateView(icon: "film", title: "Geen films", message: "Deze playlist bevat geen films.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                            if query.isEmpty {
                                Picker("Weergave", selection: Binding(get: { showGenres }, set: { value in
                                    Haptics.selection()
                                    withAnimation(.easeInOut(duration: 0.25)) { showGenres = value }
                                })) {
                                    Text("Ontdekken").tag(false)
                                    Text("Genres").tag(true)
                                }
                                .pickerStyle(.segmented)
                                .padding(.horizontal)
                                .padding(.top, 4)
                            }

                            if showGenres && query.isEmpty {
                                GenreGrid()
                                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                            } else {
                            let cont = continueWatching
                            if query.isEmpty && category == nil && !cont.isEmpty {
                                SectionHeader(title: "Verder kijken")
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 12) {
                                        ForEach(cont) { movie in
                                            NavigationLink(value: movie) {
                                                PosterCard(title: movie.name, imageURL: movie.logo,
                                                           progress: userData.progress(for: movie.url)?.fraction,
                                                           downloaded: downloadIndex.isDownloaded(movie))
                                                    .frame(width: 116)
                                                    .zoomSource(movie.url, in: zoom)
                                            }
                                            .buttonStyle(PressableStyle())
                                        }
                                    }
                                    .padding(.horizontal)
                                }
                            }

                            Section {
                                let list = movies
                                if list.isEmpty {
                                    EmptyStateView(icon: "magnifyingglass", title: "Niets gevonden",
                                                   message: "Probeer een andere zoekterm of categorie.")
                                } else {
                                    LazyVGrid(columns: Theme.posterColumns, spacing: 18) {
                                        ForEach(list) { movie in
                                            NavigationLink(value: movie) {
                                                PosterCard(title: movie.name, imageURL: movie.logo,
                                                           progress: userData.progress(for: movie.url)?.fraction,
                                                           downloaded: downloadIndex.isDownloaded(movie),
                                                           caption: movie.year.map { String($0) })
                                                    .zoomSource(movie.url, in: zoom)
                                            }
                                            .buttonStyle(PressableStyle())
                                        }
                                    }
                                    .padding(.horizontal)
                                    .id(category ?? "__all__")
                                    .transition(.opacity)
                                }
                            } header: {
                                CategoryChips(options: [CategoryChips.favorites] + library.library.movieGroups, selected: $category)
                                    .background(Theme.background.opacity(0.96))
                            }
                            }
                        }
                        .padding(.bottom, 110)
                        .animation(.easeInOut(duration: 0.25), value: category)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Films")
            .searchable(text: $search, prompt: "Zoek film")
            .task(id: search) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.2)) { query = search } }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) { SortMenu(sortAZ: $sortAZ) }
                ToolbarItem(placement: .navigationBarTrailing) { ProfileToolbarButton() }
            }
            .navigationDestination(for: MediaEntry.self) { movie in
                MovieDetailView(entry: movie).zoomDestination(movie.url, in: zoom)
            }
            .navigationDestination(for: Genre.self) { genre in
                GenreMoviesView(genre: genre)
            }
        }
    }
}

struct MovieDetailView: View {
    let entry: MediaEntry
    @State private var appeared = false
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator

    private var progress: WatchProgress? { userData.progress(for: entry.url) }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack(alignment: .bottom) {
                    RemoteImage(url: entry.logo, fallbackText: entry.name)
                        .frame(height: 380)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .blur(radius: 28)
                        .opacity(0.55)
                        .overlay(LinearGradient(colors: [.clear, Theme.background], startPoint: .center, endPoint: .bottom))

                    RemoteImage(url: entry.logo, fallbackText: entry.name, maxPixel: 700)
                        .frame(width: 190, height: 285)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
                        .padding(.bottom, 10)
                }

                VStack(spacing: 6) {
                    Text(entry.name)
                        .font(.title2.weight(.bold))
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 16)
                        .multilineTextAlignment(.center)
                    Text(entry.group)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)

                VStack(spacing: 12) {
                    Button {
                        Haptics.tap()
                        playback.play(entry)
                    } label: {
                        if let p = progress, !p.isWatched, p.fraction > 0.01 {
                            Label("Verder kijken (nog \(p.remainingMinutes) min)", systemImage: "play.fill")
                        } else {
                            Label("Afspelen", systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    if let p = progress, p.fraction > 0.01 {
                        ProgressLine(value: p.fraction)
                    }

                    DownloadControl(entry: entry)

                    HStack(spacing: 12) {
                        Button {
                            userData.toggleFavorite(entry.url)
                        } label: {
                            Label(userData.isFavorite(entry.url) ? "Favoriet" : "Toevoegen aan favorieten",
                                  systemImage: userData.isFavorite(entry.url) ? "star.fill" : "star")
                        }
                        .buttonStyle(SecondaryButtonStyle())

                        if progress != nil {
                            Button {
                                userData.markWatched(entry.url, watched: !(progress?.isWatched ?? false))
                            } label: {
                                Label(progress?.isWatched == true ? "Ongezien" : "Gezien",
                                      systemImage: progress?.isWatched == true ? "eye.slash" : "eye")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }

                    TrailerButton(title: entry.name)

                    if let versions = entry.versions, !versions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Andere versies")
                                .font(.headline)
                                .padding(.top, 6)
                            ForEach(versions, id: \.url) { v in
                                Button {
                                    Haptics.press()
                                    playback.play(v)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "play.circle.fill")
                                            .font(.title2)
                                            .foregroundStyle(Theme.accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(v.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                            Text(v.group).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(12)
                                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(PressableStyle())
                                .foregroundStyle(.white)
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 110)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .animation(.spring(response: 0.35), value: progress?.isWatched)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8).delay(0.1)) { appeared = true }
        }
    }
}
