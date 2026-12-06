import Foundation

final class LibraryStore: ObservableObject {
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var activePlaylistID: UUID?
    @Published private(set) var library = Library()
    @Published private(set) var isLoading = false
    @Published private(set) var loadingMessage = ""
    @Published var errorMessage: String?

    static let userAgent = "VLC/3.0.20 LibVLC/3.0.20"

    private let defaults = UserDefaults.standard
    private let folder: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Playlists", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        folder = base

        if let data = defaults.data(forKey: "playlists"),
           let list = try? JSONDecoder().decode([Playlist].self, from: data) {
            playlists = list
        }
        if let s = defaults.string(forKey: "activePlaylist"), let id = UUID(uuidString: s),
           playlists.contains(where: { $0.id == id }) {
            activePlaylistID = id
        } else {
            activePlaylistID = playlists.first?.id
        }
    }

    var activePlaylist: Playlist? { playlists.first { $0.id == activePlaylistID } }

    func nextEpisode(after entry: MediaEntry) -> MediaEntry? {
        guard entry.kind == .episode, let key = entry.seriesKey else { return nil }
        return library.seriesByKey[key]?.episode(after: entry)
    }

    func series(for entry: MediaEntry) -> Series? {
        guard let key = entry.seriesKey else { return nil }
        return library.seriesByKey[key]
    }

    // MARK: - Laden

    func loadActive() {
        guard let p = activePlaylist else {
            library = Library()
            return
        }
        let url = fileURL(for: p)
        guard FileManager.default.fileExists(atPath: url.path) else {
            if p.sourceURL != nil { refresh(p) }
            return
        }
        isLoading = true
        loadingMessage = "Playlist verwerken…"
        DispatchQueue.global(qos: .userInitiated).async {
            let lib = Self.parseFile(url)
            DispatchQueue.main.async {
                self.library = lib
                self.isLoading = false
            }
        }
    }

    private static func parseFile(_ url: URL) -> Library {
        guard let data = try? Data(contentsOf: url) else { return Library() }
        return Library.build(from: M3UParser.parse(M3UParser.decode(data)))
    }

    // MARK: - Toevoegen

    func addPlaylist(name: String, urlString: String, completion: @escaping (Bool) -> Void) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            errorMessage = "Dit is geen geldige URL. Hij moet beginnen met http:// of https://."
            completion(false)
            return
        }
        let cleanName = name.trimmingCharacters(in: .whitespaces)
        let playlist = Playlist(name: cleanName.isEmpty ? (url.host ?? "Mijn playlist") : cleanName,
                                sourceURL: trimmed, lastUpdated: nil)
        download(playlist) { ok in
            if ok {
                var p = playlist
                p.lastUpdated = Date()
                self.playlists.append(p)
                self.activePlaylistID = p.id
                self.persist()
                self.loadActive()
            }
            completion(ok)
        }
    }

    func importFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard M3UParser.looksLikePlaylist(data) else {
                errorMessage = "Dit bestand lijkt geen M3U-playlist te zijn."
                return
            }
            let p = Playlist(name: url.deletingPathExtension().lastPathComponent, sourceURL: nil, lastUpdated: Date())
            try data.write(to: fileURL(for: p), options: .atomic)
            playlists.append(p)
            activePlaylistID = p.id
            persist()
            loadActive()
        } catch {
            errorMessage = "Importeren mislukt: \(error.localizedDescription)"
        }
    }

    func refresh(_ playlist: Playlist) {
        guard playlist.sourceURL != nil else { return }
        download(playlist) { ok in
            guard ok else { return }
            if let i = self.playlists.firstIndex(where: { $0.id == playlist.id }) {
                self.playlists[i].lastUpdated = Date()
                self.persist()
            }
            if playlist.id == self.activePlaylistID { self.loadActive() }
        }
    }

    func select(_ playlist: Playlist) {
        activePlaylistID = playlist.id
        persist()
        loadActive()
    }

    func rename(_ playlist: Playlist, to name: String) {
        guard let i = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[i].name = name
        persist()
    }

    func delete(_ playlist: Playlist) {
        try? FileManager.default.removeItem(at: fileURL(for: playlist))
        playlists.removeAll { $0.id == playlist.id }
        if activePlaylistID == playlist.id {
            activePlaylistID = playlists.first?.id
            loadActive()
        }
        persist()
    }

    // MARK: - Intern

    private func download(_ playlist: Playlist, completion: @escaping (Bool) -> Void) {
        guard let s = playlist.sourceURL, let url = URL(string: s) else {
            completion(false)
            return
        }
        isLoading = true
        loadingMessage = "Playlist downloaden…"
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let target = fileURL(for: playlist)

        URLSession.shared.dataTask(with: request) { data, response, error in
            var failure: String?
            if let error {
                failure = "Downloaden mislukt: \(error.localizedDescription)"
            } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                failure = "De server gaf foutcode \(http.statusCode). Controleer je playlist-URL."
            } else if let data, M3UParser.looksLikePlaylist(data) {
                do { try data.write(to: target, options: .atomic) } catch {
                    failure = "Opslaan mislukt: \(error.localizedDescription)"
                }
            } else {
                failure = "De URL gaf geen geldige M3U-playlist terug."
            }
            DispatchQueue.main.async {
                self.isLoading = false
                if let failure { self.errorMessage = failure }
                completion(failure == nil)
            }
        }.resume()
    }

    private func fileURL(for p: Playlist) -> URL {
        folder.appendingPathComponent("\(p.id.uuidString).m3u")
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(playlists) { defaults.set(data, forKey: "playlists") }
        defaults.set(activePlaylistID?.uuidString, forKey: "activePlaylist")
    }
}
