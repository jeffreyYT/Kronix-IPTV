import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var userData: UserDataStore

    private var movies: [DownloadItem] { downloads.completedItems.filter { $0.entry.kind == .movie } }

    struct DownloadGroup: Identifiable {
        let name: String
        let items: [DownloadItem]
        var id: String { name }
    }

    private var seriesGroups: [DownloadGroup] {
        let episodes = downloads.completedItems.filter { $0.entry.kind == .episode }
        let grouped = Dictionary(grouping: episodes) { $0.entry.seriesName ?? "Overig" }
        return grouped.keys.sorted().map { key in
            let items = (grouped[key] ?? []).sorted {
                ($0.entry.season ?? 0, $0.entry.episode ?? 0) < ($1.entry.season ?? 0, $1.entry.episode ?? 0)
            }
            return DownloadGroup(name: key, items: items)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if downloads.items.isEmpty {
                    EmptyStateView(icon: "arrow.down.circle",
                                   title: "Nog geen downloads",
                                   message: "Download films of afleveringen om ze offline te kijken. Downloads gaan door als je scherm uit staat.")
                } else {
                    List {
                        if !downloads.activeItems.isEmpty {
                            Section("Bezig") {
                                ForEach(downloads.activeItems) { item in
                                    DownloadRow(item: item)
                                }
                                .onDelete { idx in
                                    let list = downloads.activeItems
                                    idx.forEach { downloads.remove(list[$0].entry) }
                                }
                            }
                        }

                        if !movies.isEmpty {
                            Section("Films") {
                                ForEach(movies) { item in
                                    DownloadRow(item: item)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                        Haptics.press()
                                        playback.play(item.entry)
                                    }
                                }
                                .onDelete { idx in
                                    let list = movies
                                    idx.forEach { downloads.remove(list[$0].entry) }
                                }
                            }
                        }

                        ForEach(seriesGroups) { group in
                            Section(group.name) {
                                ForEach(group.items) { item in
                                    DownloadRow(item: item)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                        Haptics.press()
                                        playback.play(item.entry)
                                    }
                                }
                                .onDelete { idx in
                                    idx.forEach { downloads.remove(group.items[$0].entry) }
                                }
                            }
                        }

                        Section {
                            HStack {
                                Label("Opslag gebruikt", systemImage: "internaldrive")
                                Spacer()
                                Text(downloads.totalBytesOnDisk.fileSizeText).foregroundStyle(.secondary)
                            }
                        } footer: {
                            Text("Tip: sluit de app niet geforceerd (omhoog vegen) tijdens het downloaden. Scherm uitzetten of een andere app openen kan wel.")
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 84) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Downloads")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { ProfileToolbarButton() } }
        }
    }
}

struct DownloadRow: View {
    let item: DownloadItem
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(url: item.entry.logo, fallbackText: item.entry.playerTitle, maxPixel: 200)
                .frame(width: 54, height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                switch item.state {
                case .downloading, .paused:
                    ProgressLine(value: item.progress)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .completed:
                    Text("Offline beschikbaar · \(max(item.bytesWritten, item.bytesExpected).fileSizeText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .failed:
                    Text(item.errorText ?? "Mislukt")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if item.state == .completed {
                Image(systemName: "play.circle.fill")
                    .font(.title)
                    .foregroundStyle(Theme.gradient)
            } else {
                DownloadControl(entry: item.entry, compact: true)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Theme.card.opacity(0.5))
    }

    private var title: String {
        if item.entry.kind == .episode {
            var t = "\(item.entry.episodeCode)"
            if let e = item.entry.episodeTitle { t += " – \(e)" }
            return t
        }
        return item.entry.name
    }

    private var statusText: String {
        let pct = Int(item.progress * 100)
        let sizes = item.bytesExpected > 0
            ? " · \(item.bytesWritten.fileSizeText) van \(item.bytesExpected.fileSizeText)"
            : ""
        return item.state == .paused ? "Gepauzeerd · \(pct)%\(sizes)" : "\(pct)%\(sizes)"
    }
}
