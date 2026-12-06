import SwiftUI

/// Sorteerkeuze in de navigatiebalk (stabiel paneel, geen uitklapmenu).
struct SortMenu: View {
    @Binding var sortAZ: Bool
    @State private var showOptions = false

    var body: some View {
        Button {
            Haptics.tap()
            showOptions = true
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
                .font(.title3)
                .foregroundStyle(.white)
        }
        .confirmationDialog("Sorteren", isPresented: $showOptions, titleVisibility: .visible) {
            Button(sortAZ ? "Nieuwste eerst" : "Nieuwste eerst ✓") { choose(false) }
            Button(sortAZ ? "A – Z ✓" : "A – Z") { choose(true) }
        }
    }

    private func choose(_ value: Bool) {
        guard value != sortAZ else { return }
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.25)) { sortAZ = value }
    }
}

extension Genre {
    var gradient: LinearGradient {
        LinearGradient(colors: [Color(hue: hue, saturation: 0.75, brightness: 0.85),
                                Color(hue: hue, saturation: 0.9, brightness: 0.35)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Raster met genre-tegels (alleen genres die in je playlist voorkomen).
struct GenreGrid: View {
    @EnvironmentObject private var library: LibraryStore
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private var available: [(genre: Genre, count: Int)] {
        Genre.all.compactMap { g in
            let n = library.library.movieGenres[g.id]?.count ?? 0
            return n > 0 ? (genre: g, count: n) : nil
        }
    }

    var body: some View {
        let list = available
        if list.isEmpty {
            EmptyStateView(icon: "square.grid.2x2",
                           title: "Geen genres gevonden",
                           message: "Je provider deelt films niet op genre in (bijv. 'Horror' of 'Komedie' in de categorienaam). Gebruik de categorieën bij Ontdekken.")
                .frame(minHeight: 300)
        } else {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(list, id: \.genre.id) { item in
                    NavigationLink(value: item.genre) {
                        GenreTile(genre: item.genre, count: item.count)
                    }
                    .buttonStyle(PressableStyle(scale: 0.96))
                }
            }
            .padding(.horizontal)
            .padding(.top, 6)
        }
    }
}

struct GenreTile: View {
    let genre: Genre
    let count: Int

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(genre.gradient)
            Image(systemName: genre.icon)
                .font(.system(size: 54, weight: .bold))
                .foregroundStyle(.white.opacity(0.22))
                .rotationEffect(.degrees(-12))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(10)
            VStack(alignment: .leading, spacing: 2) {
                Text(genre.name)
                    .font(.headline.weight(.bold))
                Text(count == 1 ? "1 film" : "\(count) films")
                    .font(.caption)
                    .opacity(0.8)
            }
            .foregroundStyle(.white)
            .padding(14)
        }
        .frame(height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
    }
}

/// Alle films in één genre, nieuwste eerst.
struct GenreMoviesView: View {
    let genre: Genre
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var downloadIndex: DownloadIndex
    @AppStorage("sort.movies.az") private var sortAZ = false

    private var movies: [MediaEntry] {
        let list = library.library.movieGenres[genre.id] ?? []
        return sortAZ ? SortInfo.alphabetical(list) { $0.name } : list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: genre.icon)
                        .font(.title2.weight(.bold))
                        .frame(width: 48, height: 48)
                        .background(genre.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading) {
                        Text(genre.name).font(.title2.weight(.bold))
                        Text("\(movies.count) films").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)

                LazyVGrid(columns: Theme.posterColumns, spacing: 18) {
                    ForEach(movies) { movie in
                        NavigationLink(value: movie) {
                            PosterCard(title: movie.name, imageURL: movie.logo,
                                       progress: userData.progress(for: movie.url)?.fraction,
                                       downloaded: downloadIndex.isDownloaded(movie),
                                       caption: movie.year.map { String($0) })
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal)
            }
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(genre.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) { SortMenu(sortAZ: $sortAZ) }
        }
    }
}
