import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @State private var account: XtreamAccount?
    @State private var accountLoaded = false
    @State private var showManage = false
    @EnvironmentObject private var downloadIndex: DownloadIndex
    @EnvironmentObject private var profiles: ProfileStore
    @State private var showAddURL = false
    @State private var showImporter = false
    @State private var confirmDeleteDownloads = false
    @State private var confirmResetProgress = false
    @State private var playlistToDelete: Playlist?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("introEnabled") private var introEnabled = true
    @AppStorage("posterTitles") private var posterTitles = false
    @AppStorage("introSound") private var introSound = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(library.playlists) { playlist in
                        playlistRow(playlist)
                    }
                    Button {
                        showAddURL = true
                    } label: {
                        Label("Playlist-URL toevoegen", systemImage: "link.badge.plus")
                    }
                    Button {
                        showImporter = true
                    } label: {
                        Label("M3U-bestand importeren", systemImage: "doc.badge.plus")
                    }
                } header: {
                    Text("Playlists")
                } footer: {
                    if !library.library.isEmpty {
                        Text("\(library.library.live.count) zenders · \(library.library.movies.count) films · \(library.library.series.count) series")
                    }
                }

                Section {
                    NavigationLink {
                        SyncSettingsView()
                    } label: {
                        SyncRowLabel()
                    }
                } header: {
                    Text("Cloud sync")
                } footer: {
                    Text("Houd profielen, Mijn lijst, kijkvoortgang, playlists en instellingen gelijk met de Windows-app.")
                }

                Section {
                    if let a = account {
                        LabeledContent("Geldig tot") {
                            if let e = a.expires {
                                Text(e.formatted(.dateTime.day().month(.wide).year()))
                                    .foregroundStyle(a.daysLeft.map { $0 < 0 ? Color.red : $0 <= 7 ? Color.orange : Color.green } ?? .secondary)
                            } else {
                                Text("Geen einddatum").foregroundStyle(.secondary)
                            }
                        }
                        if let d = a.daysLeft, d >= 0 {
                            LabeledContent("Nog", value: d == 1 ? "1 dag" : "\(d) dagen")
                        }
                        LabeledContent("Verbindingen", value: "\(a.activeConnections.isEmpty ? "0" : a.activeConnections) / \(a.maxConnections.isEmpty ? "?" : a.maxConnections)")
                        LabeledContent("Status", value: a.statusText + (a.trial ? " (proef)" : ""))
                    } else {
                        Text(accountLoaded ? "Je provider deelt geen abonnementsgegevens." : "Laden…")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Abonnement")
                }
                .task {
                    guard !accountLoaded else { return }
                    let lib = library.library
                    if let u = (lib.live.first ?? lib.movies.first)?.url {
                        account = await XtreamService.shared.account(for: u)
                    }
                    accountLoaded = true
                }

                Section {
                    Button {
                        showManage = true
                    } label: {
                        Label(LocalPrefs.shared.hidden.isEmpty ? "Categorieën beheren" : "Categorieën beheren (\(LocalPrefs.shared.hidden.count) verborgen)",
                              systemImage: "line.3.horizontal.decrease.circle")
                    }
                } header: {
                    Text("Categorieën")
                } footer: {
                    Text("Verberg categorieën die je nooit gebruikt, zoals zenders uit andere landen.")
                }
                .sheet(isPresented: $showManage) { HideGroupsSheet() }

                Section("Profiel") {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            withAnimation(kronixSpring) { profiles.showPicker = true }
                        }
                    } label: {
                        Label("Profiel wisselen of beheren", systemImage: "person.2.fill")
                    }
                }

                Section {
                    Toggle("18+-categorieën verbergen", isOn: Binding(
                        get: { userData.hideAdult },
                        set: { value in
                            userData.hideAdult = value
                            library.setHideAdult(value)
                        }))
                } header: {
                    Text("Kinderslot")
                } footer: {
                    Text("Verbergt categorieën met bijvoorbeeld 'adult', 'xxx' of '18+' in de naam. Geldt per profiel, handig voor een kinderprofiel.")
                }

                Section("Weergave") {
                    Toggle("Titels onder posters", isOn: $posterTitles)
                }

                Section("Intro") {
                    Toggle("Intro-animatie bij opstarten", isOn: $introEnabled)
                    Toggle("Intro-geluid", isOn: $introSound)
                        .disabled(!introEnabled)
                }

                Section("Afspelen") {
                    Toggle("Automatisch volgende aflevering", isOn: $userData.autoNext)
                    Picker("Standaard audio", selection: $userData.defaultAudio) {
                        ForEach(LanguageOption.audioOptions) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    Picker("Standaard ondertiteling", selection: $userData.defaultSubtitle) {
                        ForEach(LanguageOption.subtitleOptions) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                }

                Section {
                    SubtitleStyleEditor()
                } header: {
                    Text("Weergave ondertitels")
                } footer: {
                    Text("Ook tijdens het kijken aan te passen via het ondertitelingsicoon in de speler.")
                }

                Section {
                    HStack {
                        Text("Opslag downloads")
                        Spacer()
                        Text(downloadIndex.totalBytes.fileSizeText).foregroundStyle(.secondary)
                    }
                    Button("Alle downloads verwijderen", role: .destructive) { confirmDeleteDownloads = true }
                        .disabled(!downloadIndex.hasItems)
                        .confirmationDialog("Alle downloads verwijderen?", isPresented: $confirmDeleteDownloads, titleVisibility: .visible) {
                            Button("Verwijderen", role: .destructive) {
                                Haptics.warning()
                                DownloadManager.shared.removeAll()
                            }
                        }
                    Button("Kijkgeschiedenis wissen", role: .destructive) { confirmResetProgress = true }
                        .confirmationDialog("Kijkgeschiedenis wissen?", isPresented: $confirmResetProgress, titleVisibility: .visible) {
                            Button("Wissen", role: .destructive) {
                                Haptics.warning()
                                userData.clearAllProgress()
                            }
                        }
                } header: {
                    Text("Opslag")
                } footer: {
                    Text("Taalvoorkeuren per seizoen stel je in op de pagina van een serie, of in de speler via het ondertitelingsicoon.")
                }

                Section {
                    HStack {
                        Text("Versie")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Kronix IPTV door Kronix Hosting. De app bevat zelf geen zenders, films of series en verkoopt geen abonnementen; je gebruikt je eigen playlist. De app verzamelt geen persoonsgegevens: alles blijft op je eigen toestel.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .preferredColorScheme(.dark)
            .navigationTitle("Instellingen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }.fontWeight(.bold)
                }
            }
            .sheet(isPresented: $showAddURL) { AddPlaylistSheet() }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: PlaylistImportButtons.types) { result in
                if case .success(let url) = result { library.importFile(url) }
            }
            .confirmationDialog("Playlist verwijderen?",
                                isPresented: Binding(get: { playlistToDelete != nil },
                                                     set: { if !$0 { playlistToDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Verwijderen", role: .destructive) {
                    if let p = playlistToDelete { library.delete(p) }
                    playlistToDelete = nil
                }
            } message: {
                Text(playlistToDelete?.name ?? "")
            }
        }
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        HStack {
            Image(systemName: playlist.id == library.activePlaylistID ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(playlist.id == library.activePlaylistID ? Theme.accent : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).font(.body.weight(.semibold))
                Text(detail(for: playlist))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture { library.select(playlist) }
        .swipeActions {
            Button(role: .destructive) {
                playlistToDelete = playlist
            } label: {
                Label("Verwijder", systemImage: "trash")
            }
            if playlist.sourceURL != nil {
                Button {
                    library.refresh(playlist)
                } label: {
                    Label("Ververs", systemImage: "arrow.clockwise")
                }
                .tint(Theme.accent)
            }
        }
        .contextMenu {
            if playlist.sourceURL != nil {
                Button {
                    library.refresh(playlist)
                } label: {
                    Label("Verversen", systemImage: "arrow.clockwise")
                }
            }
            Button(role: .destructive) {
                playlistToDelete = playlist
            } label: {
                Label("Verwijderen", systemImage: "trash")
            }
        }
    }

    private func detail(for playlist: Playlist) -> String {
        let source = playlist.sourceURL == nil ? "Bestand" : "URL"
        guard let date = playlist.lastUpdated else { return source }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nl_NL")
        f.dateStyle = .short
        f.timeStyle = .short
        return "\(source) · bijgewerkt \(f.string(from: date))"
    }
}
