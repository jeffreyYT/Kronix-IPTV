import Foundation

enum ContentKind: String, Codable {
    case live, movie, episode
}

struct MediaEntry: Identifiable, Hashable, Codable {
    var id: String { url }
    let name: String
    let url: String
    let logo: String?
    let group: String
    let kind: ContentKind
    let seriesName: String?
    let seriesKey: String?
    let season: Int?
    let episode: Int?
    let episodeTitle: String?

    var episodeLabel: String {
        if let e = episode { return "Aflevering \(e)" }
        return episodeTitle ?? name
    }

    /// Leesbaar, bijv. "Seizoen 2 · Aflevering 5".
    var episodeCode: String {
        let seasonText = Series.seasonTitle(season ?? 1)
        guard let e = episode else { return seasonText }
        return "\(seasonText) · Aflevering \(e)"
    }

    /// Korte variant voor kleine plekken, bijv. "Afl. 5 · Seizoen 2".
    var shortEpisodeCode: String {
        let seasonText = Series.seasonTitle(season ?? 1)
        guard let e = episode else { return seasonText }
        return "Afl. \(e) · \(seasonText)"
    }

    /// Titel zoals getoond in de speler
    var playerTitle: String {
        kind == .episode ? (seriesName ?? name) : name
    }

    var playerSubtitle: String? {
        guard kind == .episode else { return nil }
        var text = episodeCode
        if let t = episodeTitle, !t.isEmpty { text += " · \(t)" }
        return text
    }
}

struct Series: Identifiable, Hashable {
    let id: String
    let name: String
    let poster: String?
    let group: String
    let seasons: [Int: [MediaEntry]]
    let seasonNumbers: [Int]

    var episodeCount: Int { seasons.values.reduce(0) { $0 + $1.count } }
    var allEpisodes: [MediaEntry] { seasonNumbers.flatMap { seasons[$0] ?? [] } }

    func episodes(in season: Int) -> [MediaEntry] { seasons[season] ?? [] }

    func episode(after entry: MediaEntry) -> MediaEntry? {
        let all = allEpisodes
        guard let index = all.firstIndex(where: { $0.url == entry.url }), index + 1 < all.count else { return nil }
        return all[index + 1]
    }

    static func seasonTitle(_ number: Int) -> String {
        number == 0 ? "Specials" : "Seizoen \(number)"
    }

    static func == (lhs: Series, rhs: Series) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var sourceURL: String?
    var lastUpdated: Date?
}

struct Library {
    var live: [MediaEntry] = []
    var movies: [MediaEntry] = []
    var series: [Series] = []
    var liveGroups: [String] = []
    var movieGroups: [String] = []
    var seriesGroups: [String] = []
    var byURL: [String: MediaEntry] = [:]
    var seriesByKey: [String: Series] = [:]
    var liveByGroup: [String: [MediaEntry]] = [:]
    var moviesByGroup: [String: [MediaEntry]] = [:]
    var seriesByGroup: [String: [Series]] = [:]

    var isEmpty: Bool { live.isEmpty && movies.isEmpty && series.isEmpty }

    static func build(from entries: [MediaEntry]) -> Library {
        var lib = Library()
        var seenLive = Set<String>()
        var seenMovie = Set<String>()
        var seenSeries = Set<String>()

        struct Accumulator {
            var name: String
            var poster: String?
            var group: String
            var seasons: [Int: [MediaEntry]]
        }
        var order: [String] = []
        var acc: [String: Accumulator] = [:]
        lib.byURL.reserveCapacity(entries.count)

        for e in entries {
            lib.byURL[e.url] = e
            switch e.kind {
            case .live:
                lib.live.append(e)
                lib.liveByGroup[e.group, default: []].append(e)
                if seenLive.insert(e.group).inserted { lib.liveGroups.append(e.group) }
            case .movie:
                lib.movies.append(e)
                lib.moviesByGroup[e.group, default: []].append(e)
                if seenMovie.insert(e.group).inserted { lib.movieGroups.append(e.group) }
            case .episode:
                let key = e.seriesKey ?? e.name
                let season = e.season ?? 1
                if acc[key] == nil {
                    acc[key] = Accumulator(name: e.seriesName ?? e.name, poster: e.logo, group: e.group, seasons: [:])
                    order.append(key)
                    if seenSeries.insert(e.group).inserted { lib.seriesGroups.append(e.group) }
                }
                acc[key]?.seasons[season, default: []].append(e)
                if acc[key]?.poster == nil, let logo = e.logo { acc[key]?.poster = logo }
            }
        }

        for key in order {
            guard let a = acc[key] else { continue }
            var sorted: [Int: [MediaEntry]] = [:]
            for (number, list) in a.seasons {
                sorted[number] = list.sorted { ($0.episode ?? Int.max, $0.name) < ($1.episode ?? Int.max, $1.name) }
            }
            let series = Series(id: key, name: a.name, poster: a.poster, group: a.group,
                                seasons: sorted, seasonNumbers: sorted.keys.sorted())
            lib.series.append(series)
            lib.seriesByKey[key] = series
            lib.seriesByGroup[series.group, default: []].append(series)
        }
        return lib
    }
}

// MARK: - Talen

enum LanguageOption: String, Codable, CaseIterable, Identifiable {
    case automatic, off, english, dutch, german, french, spanish, italian, portuguese, polish, turkish, arabic

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: return "Standaard"
        case .off: return "Uit"
        case .english: return "Engels"
        case .dutch: return "Nederlands"
        case .german: return "Duits"
        case .french: return "Frans"
        case .spanish: return "Spaans"
        case .italian: return "Italiaans"
        case .portuguese: return "Portugees"
        case .polish: return "Pools"
        case .turkish: return "Turks"
        case .arabic: return "Arabisch"
        }
    }

    var keywords: [String] {
        switch self {
        case .automatic, .off: return []
        case .english: return ["english", "eng", "en", "engels"]
        case .dutch: return ["dutch", "nederlands", "nld", "dut", "nl", "flemish", "vlaams"]
        case .german: return ["german", "deutsch", "ger", "deu", "de", "duits"]
        case .french: return ["french", "français", "francais", "fre", "fra", "fr", "frans"]
        case .spanish: return ["spanish", "español", "espanol", "spa", "es", "castellano", "latino", "spaans"]
        case .italian: return ["italian", "italiano", "ita", "it", "italiaans"]
        case .portuguese: return ["portuguese", "português", "portugues", "por", "pt", "portugees"]
        case .polish: return ["polish", "polski", "pol", "pl", "pools"]
        case .turkish: return ["turkish", "türkçe", "turkce", "tur", "tr", "turks"]
        case .arabic: return ["arabic", "ara", "ar", "عربي", "arabisch"]
        }
    }

    var isLanguage: Bool { self != .automatic && self != .off }

    static var audioOptions: [LanguageOption] { allCases.filter { $0 != .off } }
    static var subtitleOptions: [LanguageOption] { allCases }

    func matches(_ trackName: String) -> Bool {
        guard isLanguage else { return false }
        let tokens = Set(trackName.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty })
        return keywords.contains { tokens.contains($0) }
    }

    static func detect(_ trackName: String) -> LanguageOption? {
        allCases.first { $0.isLanguage && $0.matches(trackName) }
    }
}

struct SeasonPreference: Codable, Equatable {
    var audio: LanguageOption
    var subtitle: LanguageOption
}

struct WatchProgress: Codable {
    var timeMs: Int
    var durationMs: Int
    var updated: Date

    var fraction: Double { durationMs > 0 ? min(1, Double(timeMs) / Double(durationMs)) : 0 }
    var isWatched: Bool { fraction >= 0.92 }
    var remainingMinutes: Int { max(0, (durationMs - timeMs) / 60_000) }
}

// MARK: - Profielen

struct Profile: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var emoji: String
    var colorIndex: Int

    static let emojis = ["😎", "🦊", "🐼", "🦁", "🐸", "🐙", "🚀", "🎮", "⚽️", "🎬", "👾", "🌟", "🐶", "🐱", "🦄", "🍿"]
}

// MARK: - Ondertitelstijl

enum SubtitleColor: String, Codable, CaseIterable, Identifiable {
    case white, yellow, cyan, green, pink

    var id: String { rawValue }

    var label: String {
        switch self {
        case .white: return "Wit"
        case .yellow: return "Geel"
        case .cyan: return "Lichtblauw"
        case .green: return "Groen"
        case .pink: return "Roze"
        }
    }

    var rgb: (Double, Double, Double) {
        switch self {
        case .white: return (1, 1, 1)
        case .yellow: return (1, 0.86, 0.1)
        case .cyan: return (0.35, 0.9, 1)
        case .green: return (0.45, 1, 0.45)
        case .pink: return (1, 0.55, 0.85)
        }
    }

    /// Kleur als geheel getal 0xRRGGBB, zoals VLC het wil.
    var vlcValue: Int {
        let (r, g, b) = rgb
        return (Int(r * 255) << 16) | (Int(g * 255) << 8) | Int(b * 255)
    }
}

enum SubtitleBackground: String, Codable, CaseIterable, Identifiable {
    case clear, half, solid

    var id: String { rawValue }

    var label: String {
        switch self {
        case .clear: return "Geen"
        case .half: return "Half"
        case .solid: return "Zwart"
        }
    }

    var opacity: Double {
        switch self {
        case .clear: return 0
        case .half: return 0.5
        case .solid: return 0.9
        }
    }
}

struct SubtitleStyle: Equatable {
    var scale: Double
    var color: SubtitleColor
    var background: SubtitleBackground
}
