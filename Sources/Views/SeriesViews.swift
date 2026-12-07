import SwiftUI

struct SeriesListView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @State private var category: String?
    @State private var search = ""
    @State private var query = ""
    @AppStorage("sort.series.az") private var sortAZ = false
    @Namespace private var zoom

    private var seriesList: [Series] {
        let base = sortAZ ? library.library.seriesAZ : library.library.series
        var list: [Series]
        if category == CategoryChips.favorites {
            list = base.filter { userData.isFavorite("series:" + $0.id) }
        } else if let c = category {
            list = sortAZ ? base.filter { $0.group == c } : (library.library.seriesByGroup[c] ?? [])
        } else {
            list = base
        }
        if !query.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        return list
    }

    /// Series met een recent bekeken aflevering.
    private var continueWatching: [ContinueItem] {
        var seen = Set<String>()
        var result: [ContinueItem] = []
        let recent = userData.progress
            .filter { $0.value.fraction > 0.01 }
            .sorted { $0.value.updated > $1.value.updated }
        for (url, _) in recent {
            guard let e = library.library.byURL[url], e.kind == .episode,
                  let key = e.seriesKey, !seen.contains(key),
                  let s = library.library.seriesByKey[key] else { continue }
            seen.insert(key)
            if let next = SeriesDetailView.nextUp(in: s, userData: userData) {
                result.append(ContinueItem(series: s, episode: next.entry))
            }
            if result.count >= 20 { break }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.activePlaylist == nil {
                    NoPlaylistView()
                } else if library.library.series.isEmpty && library.isProcessing {
                    LibraryLoadingView()
                } else if library.library.series.isEmpty {
                    EmptyStateView(icon: "play.tv", title: "Geen series", message: "Deze playlist bevat geen series.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                            let cw = continueWatching
                            if query.isEmpty && category == nil && !cw.isEmpty {
                                SectionHeader(title: "Verder kijken")
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 12) {
                                        ForEach(cw) { item in
                                            NavigationLink(value: item.series) {
                                                PosterCard(title: item.series.name, imageURL: item.series.poster,
                                                           progress: userData.progress(for: item.episode.url)?.fraction,
                                                           caption: item.episode.shortEpisodeCode)
                                                    .frame(width: 116)
                                                    .zoomSource(item.series.id, in: zoom)
                                            }
                                            .buttonStyle(PressableStyle())
                                        }
                                    }
                                    .padding(.horizontal)
                                }
                            }

                            Section {
                                let list = seriesList
                                if list.isEmpty {
                                    EmptyStateView(icon: "magnifyingglass", title: "Niets gevonden",
                                                   message: "Probeer een andere zoekterm of categorie.")
                                } else {
                                    LazyVGrid(columns: Theme.posterColumns, spacing: 18) {
                                        ForEach(list) { series in
                                            NavigationLink(value: series) {
                                                PosterCard(title: series.name, imageURL: series.poster,
                                                           caption: seasonsCaption(series))
                                                    .zoomSource(series.id, in: zoom)
                                            }
                                            .buttonStyle(PressableStyle())
                                        }
                                    }
                                    .padding(.horizontal)
                                    .id(category ?? "__all__")
                                    .transition(.opacity)
                                }
                            } header: {
                                CategoryChips(options: [CategoryChips.favorites] + library.library.seriesGroups, selected: $category)
                                    .background(Theme.background.opacity(0.96))
                            }
                        }
                        .padding(.bottom, 110)
                        .animation(.easeInOut(duration: 0.25), value: category)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Series")
            .searchable(text: $search, prompt: "Zoek serie")
            .task(id: search) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.2)) { query = search } }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) { SortMenu(sortAZ: $sortAZ) }
                ToolbarItem(placement: .navigationBarTrailing) { ProfileToolbarButton() }
            }
            .navigationDestination(for: Series.self) { series in
                SeriesDetailView(series: series).zoomDestination(series.id, in: zoom)
            }
        }
    }

    private func seasonsCaption(_ s: Series) -> String {
        let n = s.seasonNumbers.count
        return n == 1 ? "1 seizoen" : "\(n) seizoenen"
    }
}

struct ContinueItem: Identifiable {
    let series: Series
    let episode: MediaEntry
    var id: String { series.id }
}

struct SeriesDetailView: View {
    let series: Series
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var playback: PlaybackCoordinator
    @State private var season: Int
    @State private var showLanguage = false
    @State private var direction: Edge = .trailing
    @State private var showSeasonPicker = false
    @State private var appeared = false

    init(series: Series) {
        self.series = series
        _season = State(initialValue: series.seasonNumbers.first ?? 1)
    }

    static func nextUp(in series: Series, userData: UserDataStore) -> (entry: MediaEntry, resume: Bool)? {
        let all = series.allEpisodes
        guard let first = all.first else { return nil }
        var lastIndex: Int?
        var lastDate = Date.distantPast
        for (i, e) in all.enumerated() {
            if let p = userData.progress(for: e.url), p.updated > lastDate {
                lastDate = p.updated
                lastIndex = i
            }
        }
        guard let li = lastIndex else { return (first, false) }
        if userData.progress(for: all[li].url)?.isWatched == true {
            return li + 1 < all.count ? (all[li + 1], false) : (first, false)
        }
        return (all[li], true)
    }

    private var episodes: [MediaEntry] { series.episodes(in: season) }
    private var favoriteKey: String { "series:" + series.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                VStack(spacing: 12) {
                    if let next = Self.nextUp(in: series, userData: userData) {
                        Button {
                            Haptics.press()
                            playback.play(next.entry)
                        } label: {
                            Label(next.resume ? "Verder kijken · \(next.entry.episodeCode)" : "Afspelen · \(next.entry.episodeCode)",
                                  systemImage: "play.fill")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }

                    HStack(spacing: 12) {
                        Button {
                            userData.toggleFavorite(favoriteKey)
                        } label: {
                            Label(userData.isFavorite(favoriteKey) ? "In favorieten" : "Favoriet",
                                  systemImage: userData.isFavorite(favoriteKey) ? "star.fill" : "star")
                        }
                        .buttonStyle(SecondaryButtonStyle())

                        Button {
                            Haptics.press()
                            downloads.startAll(episodes)
                        } label: {
                            Label(series.isCollection ? "Download alles" : "Download seizoen", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }

                    if !series.isCollection {
                        TrailerButton(title: series.name)
                    }
                }
                .padding(.horizontal)

                seasonBar
                    .padding(.horizontal)

                languageRow
                    .padding(.horizontal)

                LazyVStack(spacing: 10) {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                        EpisodeRow(episode: episode, fallbackImage: series.poster)
                            .onTapGesture {
                                Haptics.tap()
                                playback.play(episode)
                            }
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 24)
                            .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(Double(min(index, 8)) * 0.04),
                                       value: appeared)
                    }
                }
                .padding(.horizontal)
                .id(season)
                .transition(.asymmetric(insertion: .move(edge: direction).combined(with: .opacity),
                                        removal: .opacity))
                .simultaneousGesture(
                    DragGesture(minimumDistance: 30).onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height) * 1.5,
                              let i = series.seasonNumbers.firstIndex(of: season) else { return }
                        let next = value.translation.width < 0 ? i + 1 : i - 1
                        guard series.seasonNumbers.indices.contains(next) else { return }
                        Haptics.selection()
                        direction = value.translation.width < 0 ? .trailing : .leading
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { season = series.seasonNumbers[next] }
                    }
                )
            }
            .padding(.bottom, 110)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(series.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLanguage) {
            SeasonLanguageSheet(series: series, season: season)
        }
        .overlay {
            if showSeasonPicker {
                SeasonPickerOverlay(series: series, selected: season) { picked in
                    if let picked, picked != season {
                        Haptics.selection()
                        direction = picked > season ? .trailing : .leading
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { season = picked }
                    }
                    withAnimation(.easeInOut(duration: 0.25)) { showSeasonPicker = false }
                }
                .transition(.opacity)
            }
        }
        .onAppear { appeared = true }
        .toolbar(showSeasonPicker ? .hidden : .visible, for: .navigationBar)
        .toolbar(showSeasonPicker ? .hidden : .visible, for: .tabBar)
    }

    /// Grote, duidelijke seizoensknop (zoals bij Netflix) met het aantal afleveringen ernaast.
    private var seasonBar: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.25)) { showSeasonPicker = true }
            } label: {
                HStack(spacing: 10) {
                    Text(series.title(forSeason: season))
                        .font(.title3.weight(.bold))
                        .contentTransition(.opacity)
                    if series.seasonNumbers.count > 1 {
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.bold))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(Theme.card, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .disabled(series.seasonNumbers.count <= 1)

            Spacer()

            Text(episodes.count == 1 ? "1 aflevering" : "\(episodes.count) afleveringen")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: series.poster, fallbackText: series.name)
                .frame(height: 260)
                .frame(maxWidth: .infinity)
                .clipped()
                .blur(radius: 26)
                .opacity(0.55)
                .overlay(LinearGradient(colors: [.clear, Theme.background], startPoint: .top, endPoint: .bottom))

            HStack(alignment: .bottom, spacing: 16) {
                RemoteImage(url: series.poster, fallbackText: series.name, maxPixel: 600)
                    .frame(width: 120, height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.6), radius: 14, y: 6)
                VStack(alignment: .leading, spacing: 6) {
                    Text(series.name)
                        .font(.title2.weight(.bold))
                        .lineLimit(3)
                    Text(headerCaption)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(series.group)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
        }
    }

    private var headerCaption: String {
        let n = series.seasonNumbers.count
        let seasons = n == 1 ? "1 seizoen" : "\(n) seizoenen"
        return "\(seasons) · \(series.episodeCount) afleveringen"
    }

    private var languageRow: some View {
        let pref = userData.preference(seriesKey: series.id, season: season)
        let custom = userData.hasSeasonPreference(seriesKey: series.id, season: season)
        return Button {
            showLanguage = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "captions.bubble.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.gradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Taal voor \(series.title(forSeason: season).lowercased())")
                        .font(.subheadline.weight(.semibold))
                    Text("Audio: \(pref.audio.label) · Ondertiteling: \(pref.subtitle.label)\(custom ? "" : " (standaard)")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct EpisodeRow: View {
    let episode: MediaEntry
    let fallbackImage: String?
    @EnvironmentObject private var userData: UserDataStore

    var body: some View {
        let progress = userData.progress(for: episode.url)
        HStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                RemoteImage(url: episode.logo ?? fallbackImage, fallbackText: episode.episodeLabel, maxPixel: 300)
                    .frame(width: 128, height: 72)
                    .clipped()
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let p = progress, p.fraction > 0.01 {
                    ProgressLine(value: p.fraction).padding(5)
                }
            }
            .frame(width: 128, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(episode.episodeLabel)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    if progress?.isWatched == true {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.accent2)
                    }
                }
                if episode.partTitle == nil, let title = episode.episodeTitle {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            DownloadControl(entry: episode, compact: true)
        }
        .padding(10)
        .background(Theme.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                userData.markWatched(episode.url, watched: !(progress?.isWatched ?? false))
            } label: {
                Label(progress?.isWatched == true ? "Markeer als ongezien" : "Markeer als gezien",
                      systemImage: progress?.isWatched == true ? "eye.slash" : "eye")
            }
        }
    }
}

struct SeasonLanguageSheet: View {
    let series: Series
    let season: Int
    @EnvironmentObject private var userData: UserDataStore
    @Environment(\.dismiss) private var dismiss
    @State private var audio: LanguageOption = .automatic
    @State private var subtitle: LanguageOption = .automatic
    @State private var allSeasons = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        audio = .english
                        subtitle = .english
                    } label: {
                        Label("Alles in het Engels", systemImage: "globe")
                    }
                    Button {
                        audio = .english
                        subtitle = .dutch
                    } label: {
                        Label("Engels met Nederlandse ondertiteling", systemImage: "captions.bubble")
                    }
                } header: {
                    Text("Snel kiezen")
                }

                Section {
                    Picker("Audio", selection: $audio) {
                        ForEach(LanguageOption.audioOptions) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    Picker("Ondertiteling", selection: $subtitle) {
                        ForEach(LanguageOption.subtitleOptions) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text(series.title(forSeason: season))
                } footer: {
                    Text("Elke aflevering start automatisch met deze keuze. Is de gekozen ondertiteling er niet, dan blijft ondertiteling uit. \"Standaard\" gebruikt wat de stream zelf aangeeft.")
                }

                if series.seasonNumbers.count > 1 {
                    Section {
                        Toggle("Toepassen op alle seizoenen", isOn: $allSeasons)
                    }
                }
            }
            .navigationTitle("Audio & ondertiteling")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuleren") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Opslaan") {
                        Haptics.success()
                        userData.setPreference(SeasonPreference(audio: audio, subtitle: subtitle),
                                               seriesKey: series.id,
                                               seasons: allSeasons ? series.seasonNumbers : [season])
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                let p = userData.preference(seriesKey: series.id, season: season)
                audio = p.audio
                subtitle = p.subtitle
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

/// Volledig scherm seizoenskiezer: grote, goed leesbare namen.
struct SeasonPickerOverlay: View {
    let series: Series
    let selected: Int
    let onClose: (Int?) -> Void
    @State private var appeared = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.6))
                .ignoresSafeArea()
                .onTapGesture { onClose(nil) }

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 6) {
                        Spacer(minLength: 120)
                        ForEach(Array(series.seasonNumbers.enumerated()), id: \.element) { index, number in
                            let isSelected = number == selected
                            let count = series.episodes(in: number).count
                            Button {
                                onClose(number)
                            } label: {
                                VStack(spacing: 2) {
                                    Text(series.title(forSeason: number))
                                        .font(.system(size: isSelected ? 30 : 24, weight: isSelected ? .heavy : .semibold))
                                        .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.6))
                                    Text(count == 1 ? "1 aflevering" : "\(count) afleveringen")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(isSelected ? 0.8 : 0.45))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle(scale: 0.96))
                            .id(number)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 16)
                            .animation(.spring(response: 0.45, dampingFraction: 0.8).delay(Double(min(index, 12)) * 0.03),
                                       value: appeared)
                        }
                        Spacer(minLength: 160)
                    }
                }
                .onAppear {
                    proxy.scrollTo(selected, anchor: .center)
                    appeared = true
                }
            }

            VStack {
                Spacer()
                Button {
                    onClose(nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 60, height: 60)
                        .background(Color.white, in: Circle())
                        .shadow(radius: 10)
                }
                .buttonStyle(PressableStyle())
                .padding(.bottom, 30)
            }
        }
    }
}
