import Foundation
import UIKit

final class LibraryStore: ObservableObject {
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var activePlaylistID: UUID?
    @Published private(set) var library = Library()
    @Published private(set) var isLoading = false
    /// Playlist wordt op de achtergrond verwerkt; de app blijft gewoon bruikbaar.
    @Published private(set) var isProcessing = false
    private var processingID: UUID?
    @Published private(set) var loadingMessage = ""
    @Published var errorMessage: String? {
        didSet { if errorMessage != nil { Haptics.error() } }
    }

    static let userAgent = "VLC/3.0.20 LibVLC/3.0.20"

    private let defaults = UserDefaults.standard
    private let folder: URL
    private var allEntries: [MediaEntry] = []
    private(set) var hideAdult = false
    /// Kinderprofiel: alleen kindvriendelijke categorieën.
    private(set) var kidsOnly = false

    private static let adultWords = ["adult", "xxx", "18+", "+18", "porn", "erotic", "sexy", "for adults", "volwassen"]

    private static let kidsWords = ["kids", "kid ", "kinder", "kinderen", "jeugd", "junior", "children", "child", "cartoon",
                                    "animatie", "animation", "anime", "disney", "pixar", "dreamworks", "family", "familie",
                                    "nickelodeon", "nick jr", "nickjr", "baby", "boomerang", "zappelin", "jimjam", "pbs kids"]

    static func isKids(_ text: String) -> Bool {
        let g = " " + text.lowercased() + " "
        return kidsWords.contains { g.contains($0) }
    }

    static func isAdult(_ group: String) -> Bool {
        let g = group.lowercased()
        return adultWords.contains { g.contains($0) }
    }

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
        guard processingID != p.id else { return }
        processingID = p.id
        isProcessing = true
        let hide = hideAdult
        let kids = kidsOnly
        let cache = cacheURL(for: p)
        DispatchQueue.global(qos: .userInitiated).async {
            let cached = Self.readCache(cache, source: url)
            let entries = cached ?? Self.parseFile(url)
            let lib = Self.build(entries, hideAdult: hide, kids: kids)
            DispatchQueue.main.async {
                self.allEntries = entries
                self.library = lib
                self.isProcessing = false
                self.processingID = nil
                self.refreshIfStale(p)
            }
            if cached == nil {
                DispatchQueue.global(qos: .utility).async { Self.writeCache(entries, to: cache) }
            }
        }
    }

    /// 18+-categorieën verbergen of tonen (per profiel).
    func setHideAdult(_ hide: Bool) {
        setFilter(hideAdult: hide, kids: kidsOnly)
    }

    /// Filter van het actieve profiel toepassen (18+ verbergen, kinderprofiel).
    func setFilter(hideAdult hide: Bool, kids: Bool) {
        guard hide != hideAdult || kids != kidsOnly else { return }
        hideAdult = hide
        kidsOnly = kids
        guard !allEntries.isEmpty else { return }
        let entries = allEntries
        DispatchQueue.global(qos: .userInitiated).async {
            let lib = Self.build(entries, hideAdult: hide, kids: kids)
            DispatchQueue.main.async { self.library = lib }
        }
    }

    private static func build(_ entries: [MediaEntry], hideAdult: Bool, kids: Bool) -> Library {
        if kids {
            return Library.build(from: entries.filter { !isAdult($0.group) && (isKids($0.group) || ($0.kind == .live && isKids($0.name))) })
        }
        return Library.build(from: hideAdult ? entries.filter { !isAdult($0.group) } : entries)
    }

    private static func parseFile(_ url: URL) -> [MediaEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return M3UParser.parse(data)
    }

    // MARK: - Snelle cache

    /// Verhoog dit als de parser verandert, zodat oude caches opnieuw worden opgebouwd.
    private static let cacheVersion = "KXC6"
    private static let fieldSep: Character = "\u{1F}"
    private static let recordSep: Character = "\u{1E}"

    private func cacheURL(for p: Playlist) -> URL {
        folder.appendingPathComponent("\(p.id.uuidString).cache")
    }

    /// Leest de verwerkte playlist direct in, zolang hij nieuwer is dan het M3U-bestand.
    private static func readCache(_ cache: URL, source: URL) -> [MediaEntry]? {
        let fm = FileManager.default
        guard let cacheDate = (try? fm.attributesOfItem(atPath: cache.path))?[.modificationDate] as? Date,
              let sourceDate = (try? fm.attributesOfItem(atPath: source.path))?[.modificationDate] as? Date,
              cacheDate >= sourceDate,
              let data = try? Data(contentsOf: cache, options: .mappedIfSafe) else { return nil }
        let bytes = [UInt8](data)
        let rs: UInt8 = 0x1E
        let fs: UInt8 = 0x1F
        var records = bytes.split(separator: rs, omittingEmptySubsequences: true)
        guard let header = records.first, String(decoding: header, as: UTF8.self) == cacheVersion else { return nil }
        records.removeFirst()
        let recs = records

        let count = recs.count
        let chunks = max(1, min(ProcessInfo.processInfo.activeProcessorCount * 2, count / 4000 + 1))
        let size = (count + chunks - 1) / chunks
        var parts = [[MediaEntry]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { buffer in
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                let lo = c * size
                let hi = min(count, lo + size)
                guard lo < hi else { return }
                var local: [MediaEntry] = []
                local.reserveCapacity(hi - lo)
                for r in lo..<hi {
                    let f = recs[r].split(separator: fs, omittingEmptySubsequences: false)
                        .map { String(decoding: $0, as: UTF8.self) }
                    guard f.count == 10, let kind = ContentKind(rawValue: f[0]) else { continue }
                    local.append(MediaEntry(name: f[1], url: f[2], logo: f[3].isEmpty ? nil : f[3], group: f[4], kind: kind,
                                            seriesName: f[5].isEmpty ? nil : f[5], seriesKey: f[6].isEmpty ? nil : f[6],
                                            season: Int(f[7]), episode: Int(f[8]),
                                            episodeTitle: f[9].isEmpty ? nil : f[9]))
                }
                buffer[c] = local
            }
        }
        return parts.flatMap { $0 }
    }

    private static func writeCache(_ entries: [MediaEntry], to cache: URL) {
        func clean(_ v: String?) -> String {
            guard let v else { return "" }
            return String(v.filter { $0 != fieldSep && $0 != recordSep })
        }
        var parts: [String] = [cacheVersion]
        parts.reserveCapacity(entries.count + 1)
        for e in entries {
            parts.append([e.kind.rawValue, clean(e.name), clean(e.url), clean(e.logo), clean(e.group),
                          clean(e.seriesName), clean(e.seriesKey), e.season.map(String.init) ?? "",
                          e.episode.map(String.init) ?? "", clean(e.episodeTitle)].joined(separator: String(fieldSep)))
        }
        let text = parts.joined(separator: String(recordSep))
        try? Data(text.utf8).write(to: cache, options: .atomic)
    }

    /// Playlist-URL's worden op de achtergrond ververst als ze ouder zijn dan 24 uur.
    private func refreshIfStale(_ playlist: Playlist) {
        guard playlist.sourceURL != nil else { return }
        if let updated = playlist.lastUpdated, Date().timeIntervalSince(updated) < 24 * 3600 { return }
        refresh(playlist, silent: true)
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

    /// Voor cloud sync: playlist op de achtergrond toevoegen zonder de actieve playlist te wisselen.
    func addPlaylistSilently(name: String, urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !playlists.contains(where: { $0.sourceURL == trimmed }),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        let playlist = Playlist(name: name.isEmpty ? (url.host ?? "Mijn playlist") : name, sourceURL: trimmed, lastUpdated: nil)
        playlists.append(playlist)
        let first = activePlaylistID == nil
        if first { activePlaylistID = playlist.id }
        persist()
        download(playlist, silent: true) { ok in
            guard ok, let i = self.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
            self.playlists[i].lastUpdated = Date()
            self.persist()
            if playlist.id == self.activePlaylistID { self.loadActive() }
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

    func refresh(_ playlist: Playlist, silent: Bool = false) {
        guard playlist.sourceURL != nil else { return }
        download(playlist, silent: silent) { ok in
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
        try? FileManager.default.removeItem(at: cacheURL(for: playlist))
        playlists.removeAll { $0.id == playlist.id }
        if activePlaylistID == playlist.id {
            activePlaylistID = playlists.first?.id
            loadActive()
        }
        persist()
    }

    // MARK: - Intern

    private func download(_ playlist: Playlist, silent: Bool = false, completion: @escaping (Bool) -> Void) {
        guard let s = playlist.sourceURL, let url = URL(string: s) else {
            completion(false)
            return
        }
        if !silent {
            isLoading = true
            loadingMessage = "Playlist downloaden…"
        }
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
                if !silent { self.isLoading = false }
                if let failure, !silent { self.errorMessage = failure }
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
