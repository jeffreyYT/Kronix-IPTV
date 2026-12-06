import SwiftUI

struct LiveTVView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator
    @State private var category: String?
    @State private var search = ""
    @State private var query = ""

    private var channels: [MediaEntry] {
        var list: [MediaEntry]
        if category == CategoryChips.favorites {
            list = library.library.live.filter { userData.isFavorite($0.url) }
        } else if let c = category {
            list = library.library.liveByGroup[c] ?? []
        } else {
            list = library.library.live
        }
        if !query.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        return list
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
                        CategoryChips(options: [CategoryChips.favorites] + library.library.liveGroups, selected: $category)
                        let list = channels
                        if list.isEmpty {
                            EmptyStateView(icon: category == CategoryChips.favorites ? "star" : "magnifyingglass",
                                           title: category == CategoryChips.favorites ? "Nog geen favorieten" : "Niets gevonden",
                                           message: category == CategoryChips.favorites
                                               ? "Veeg een zender naar links of tik op de ster om hem toe te voegen."
                                               : "Probeer een andere zoekterm of categorie.")
                        } else {
                            List(list) { channel in
                                ChannelRow(channel: channel, isFavorite: userData.isFavorite(channel.url)) {
                                    userData.toggleFavorite(channel.url)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Haptics.press()
                                    playback.play(channel)
                                }
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(.white.opacity(0.08))
                                .swipeActions(edge: .trailing) {
                                    Button {
                                        userData.toggleFavorite(channel.url)
                                    } label: {
                                        Label("Favoriet", systemImage: userData.isFavorite(channel.url) ? "star.slash" : "star")
                                    }
                                    .tint(.yellow)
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
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { ProfileToolbarButton() } }
        }
    }
}

struct ChannelRow: View {
    let channel: MediaEntry
    let isFavorite: Bool
    let toggleFavorite: () -> Void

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
                Text(channel.group)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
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
