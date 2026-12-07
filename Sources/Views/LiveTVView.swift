import SwiftUI

struct LiveTVView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var profiles: ProfileStore
    @ObservedObject private var xt = XtreamService.shared
    @ObservedObject private var prefs = LocalPrefs.shared
    @State private var category: String?
    @State private var search = ""
    @State private var query = ""
    @State private var guideFor: MediaEntry?
    @State private var showManage = false

    static let recentChip = "🕘 Laatst bekeken"

    private var channels: [MediaEntry] {
        var list: [MediaEntry]
        if category == CategoryChips.favorites {
            list = library.library.live.filter { userData.isFavorite($0.url) }
        } else if category == Self.recentChip {
            let lib = library.library
            list = prefs.recent.compactMap { u in lib.byURL[u] }
        } else if let c = category {
            list = library.library.liveByGroup[c] ?? []
        } else {
            list = library.library.live
            if !prefs.hidden.isEmpty { list = list.filter { !prefs.isHidden($0.group, "l") } }
        }
        if !query.isEmpty {
            list = (category == nil ? library.library.live : list).filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        return list
    }

    /// Favoriete en laatst bekeken zenders voor de rij "Nu op tv".
    private var nowChannels: [MediaEntry] {
        let lib = library.library
        var seen = Set<String>()
        var out: [MediaEntry] = []
        for c in lib.live where userData.isFavorite(c.url) && seen.insert(c.url).inserted { out.append(c) }
        for u in prefs.recent { if let c = lib.byURL[u], seen.insert(u).inserted { out.append(c) } }
        return Array(out.prefix(14))
    }

    private func play(_ channel: MediaEntry) {
        Haptics.press()
        prefs.pushRecent(channel.url)
        playback.play(channel)
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.activePlaylist == nil {
                    NoPlaylistView()
                } else if library.library.live.isEmpty && library.isProcessing {
                    LibraryLoadingView()
                } else if library.library.live.isEmpty {
                    EmptyStateView(icon: "dot.radiowaves.left.and.right", title: "Geen live-zenders",
                                   message: "Deze playlist bevat geen live TV.")
                } else {
                    VStack(spacing: 0) {
                        let options = [CategoryChips.favorites] + (prefs.recent.isEmpty ? [] : [Self.recentChip])
                            + prefs.visible(library.library.liveGroups, "l")
                        CategoryChips(options: options, selected: $category)
                        let list = channels
                        if list.isEmpty {
                            EmptyStateView(icon: category == CategoryChips.favorites ? "star" : "magnifyingglass",
                                           title: category == CategoryChips.favorites ? "Nog geen favorieten" : "Niets gevonden",
                                           message: category == CategoryChips.favorites
                                               ? "Veeg een zender naar links of tik op de ster om hem toe te voegen."
                                               : "Probeer een andere zoekterm of categorie.")
                        } else {
                            List {
                                if category == nil && query.isEmpty && !nowChannels.isEmpty {
                                    NowOnTVRow(channels: nowChannels) { play($0) }
                                        .listRowInsets(EdgeInsets())
                                        .listRowBackground(Color.clear)
                                        .listRowSeparator(.hidden)
                                }
                                ForEach(list) { channel in
                                    ChannelRow(channel: channel, isFavorite: userData.isFavorite(channel.url),
                                               toggleFavorite: { userData.toggleFavorite(channel.url) },
                                               openGuide: { guideFor = channel })
                                        .contentShape(Rectangle())
                                        .onTapGesture { play(channel) }
                                        .onAppear { xt.request(channel.url) }
                                        .listRowBackground(Color.clear)
                                        .listRowSeparatorTint(.white.opacity(0.08))
                                        .swipeActions(edge: .trailing) {
                                            Button {
                                                userData.toggleFavorite(channel.url)
                                            } label: {
                                                Label("Favoriet", systemImage: userData.isFavorite(channel.url) ? "star.slash" : "star")
                                            }
                                            .tint(.yellow)
                                            Button {
                                                guideFor = channel
                                            } label: {
                                                Label("Gids", systemImage: "list.bullet.rectangle")
                                            }
                                            .tint(Theme.accent)
                                        }
                                }
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 84) }
                            .id(category ?? "__all__")
                            .transition(.opacity)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Live TV")
            .searchable(text: $search, prompt: "Zoek zender")
            .task(id: search) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !Task.isCancelled { query = search }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        Haptics.tap()
                        showManage = true
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityLabel("Categorieën beheren")
                }
                ToolbarItem(placement: .navigationBarTrailing) { ProfileToolbarButton() }
            }
            .sheet(item: $guideFor) { ch in
                GuideSheet(channel: ch) { entry in
                    guideFor = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        if entry.url == ch.url { play(ch) } else { playback.play(entry) }
                    }
                }
            }
            .sheet(isPresented: $showManage) { HideGroupsSheet() }
            .onAppear { prefs.use(profile: profiles.activeID) }
            .onChange(of: profiles.activeID) { id in prefs.use(profile: id) }
        }
    }
}

struct ChannelRow: View {
    let channel: MediaEntry
    let isFavorite: Bool
    let toggleFavorite: () -> Void
    var openGuide: (() -> Void)? = nil
    @ObservedObject private var xt = XtreamService.shared

    var body: some View {
        HStack(spacing: 14) {
            RemoteImage(url: channel.logo, contentMode: .fit, fallbackText: channel.name, maxPixel: 160)
                .frame(width: 64, height: 44)
                .padding(4)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(channel.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                if let n = xt.nowPlaying(channel.url) {
                    Text(n.now.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                    Text("\(XtreamService.time(n.now.start))–\(XtreamService.time(n.now.end))" + (n.next.map { " · daarna \($0.title)" } ?? ""))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ProgressView(value: n.now.progress)
                        .tint(Theme.accent2)
                        .scaleEffect(x: 1, y: 0.6, anchor: .center)
                } else {
                    Text(channel.group)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let openGuide {
                Button(action: openGuide) {
                    Image(systemName: "list.bullet.rectangle")
                        .foregroundStyle(.secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }
            Button(action: toggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .foregroundStyle(isFavorite ? Color.yellow : Color.secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }
}

/// "Nu op tv": favoriete en laatst bekeken zenders met het programma van nu.
struct NowOnTVRow: View {
    let channels: [MediaEntry]
    let onPlay: (MediaEntry) -> Void
    @ObservedObject private var xt = XtreamService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nu op tv")
                .font(.headline)
                .padding(.horizontal)
                .padding(.top, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(channels) { ch in
                        Button { onPlay(ch) } label: {
                            HStack(spacing: 10) {
                                RemoteImage(url: ch.logo, contentMode: .fit, fallbackText: ch.name, maxPixel: 120)
                                    .frame(width: 46, height: 32)
                                    .padding(3)
                                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    let n = xt.nowPlaying(ch.url)
                                    Text(n?.now.title ?? ch.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text(n.map { "\(ch.name) · tot \(XtreamService.time($0.now.end))" } ?? ch.group)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if let n {
                                        ProgressView(value: n.now.progress)
                                            .tint(Theme.accent2)
                                            .scaleEffect(x: 1, y: 0.6, anchor: .center)
                                    }
                                }
                                .frame(width: 150, alignment: .leading)
                            }
                            .padding(10)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                        .foregroundStyle(.white)
                        .onAppear { xt.request(ch.url) }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 10)
            }
        }
    }
}

/// Tv-gids van één zender: gisteren t/m morgen, met terugkijken.
struct GuideSheet: View {
    let channel: MediaEntry
    let onPlay: (MediaEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var programs: [EPGProgram] = []
    @State private var loading = true

    private var days: [(String, [EPGProgram])] {
        var out: [(String, [EPGProgram])] = []
        for p in programs {
            let d = XtreamService.dayLabel(p.start)
            if out.last?.0 == d { out[out.count - 1].1.append(p) } else { out.append((d, [p])) }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("Gids laden…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if programs.isEmpty {
                    EmptyStateView(icon: "list.bullet.rectangle", title: "Geen gids",
                                   message: "Je provider heeft geen gids voor deze zender.")
                } else {
                    ScrollViewReader { proxy in
                        List {
                            if !programs.contains(where: { $0.archiveURL != nil }) {
                                Text("Terugkijken is bij je provider niet beschikbaar voor deze zender.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .listRowBackground(Color.clear)
                            }
                            ForEach(days, id: \.0) { day in
                                Section(day.0) {
                                    ForEach(day.1) { p in
                                        row(p).id(p.id)
                                    }
                                }
                            }
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                        .onAppear {
                            if let cur = programs.first(where: { $0.isNow }) {
                                DispatchQueue.main.async { proxy.scrollTo(cur.id, anchor: .center) }
                            }
                        }
                    }
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(channel.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Sluiten") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onPlay(channel)
                    } label: {
                        Label("Live", systemImage: "play.fill")
                    }
                }
            }
            .task {
                programs = await XtreamService.shared.dayGuide(channel.url)
                loading = false
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func row(_ p: EPGProgram) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(XtreamService.time(p.start))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(p.isNow ? Theme.accent2 : .secondary)
                .frame(width: 48, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(p.isPast && p.archiveURL == nil ? .secondary : .primary)
                    .lineLimit(2)
                if !p.desc.isEmpty {
                    Text(p.desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if p.isNow {
                    ProgressView(value: p.progress).tint(Theme.accent2)
                }
            }
            Spacer(minLength: 4)
            if let entry = XtreamService.catchUpEntry(channel: channel, program: p) {
                Button {
                    Haptics.press()
                    onPlay(entry)
                } label: {
                    Label("Terug", systemImage: "gobackward")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.accent.opacity(0.25), in: Capsule())
                }
                .buttonStyle(.plain)
            } else if p.isNow {
                Button {
                    onPlay(channel)
                } label: {
                    Text("LIVE")
                        .font(.caption.weight(.heavy))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .listRowBackground(p.isNow ? Theme.accent.opacity(0.15) : Theme.card)
    }
}

/// Categorieën verbergen die je nooit gebruikt (per profiel, op dit toestel).
struct HideGroupsSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var prefs = LocalPrefs.shared
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "l"

    private var groups: [String] {
        switch kind {
        case "m": return library.library.movieGroups
        case "s": return library.library.seriesGroups
        default: return library.library.liveGroups
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Soort", selection: $kind) {
                        Text("Live TV").tag("l")
                        Text("Films").tag("m")
                        Text("Series").tag("s")
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("Uitgezette categorieën verdwijnen uit de lijsten en van Home. Zoeken vindt ze nog wel.")
                }
                Section {
                    ForEach(groups, id: \.self) { g in
                        Toggle(g, isOn: Binding(
                            get: { !prefs.isHidden(g, kind) },
                            set: { prefs.setHidden(g, kind, !$0) }
                        ))
                        .tint(Theme.accent)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Categorieën beheren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
