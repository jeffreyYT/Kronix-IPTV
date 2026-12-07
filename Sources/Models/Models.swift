import Foundation
import CryptoKit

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
    /// Bij gebundelde reeksen (bijv. Formule 1): naam van het onderdeel, zoals "GP23 Abu Dhabi".
    var partTitle: String? = nil
    /// Andere versies van dezelfde film (andere taal, kwaliteit of bron).
    var versions: [MediaEntry]? = nil

    var episodeLabel: String {
        if partTitle != nil { return episodeTitle ?? name }
        if let e = episode { return "Aflevering \(e)" }
        return episodeTitle ?? name
    }

    /// Leesbaar, bijv. "Seizoen 2 · Aflevering 5".
    var episodeCode: String {
        if let part = partTitle { return "\(part) · \(episodeTitle ?? name)" }
        let seasonText = Series.seasonTitle(season ?? 1)
        guard let e = episode else { return seasonText }
        return "\(seasonText) · Aflevering \(e)"
    }

    /// Korte variant voor kleine plekken, bijv. "Afl. 5 · Seizoen 2".
    var shortEpisodeCode: String {
        if let part = partTitle { return "\(episodeTitle ?? name) · \(part)" }
        let seasonText = Series.seasonTitle(season ?? 1)
        guard let e = episode else { return seasonText }
        return "Afl. \(e) · \(seasonText)"
    }

    /// Jaartal uit de titel, bijv. "Dune (2021)" → 2021.
    var year: Int? { SortInfo.year(name) }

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
    /// Eigen namen per "seizoen" (alleen bij gebundelde reeksen, bijv. "GP23 Abu Dhabi").
    var seasonTitles: [Int: String] = [:]

    var isCollection: Bool { id.hasPrefix("c-") }
    func title(forSeason number: Int) -> String { seasonTitles[number] ?? Series.seasonTitle(number) }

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
    /// Films alfabetisch (standaard staat alles op "nieuwste eerst").
    var moviesAZ: [MediaEntry] = []
    var seriesAZ: [Series] = []
    /// Films per genre (sleutel = Genre.id), nieuwste eerst.
    var movieGenres: [String: [MediaEntry]] = [:]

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

        // Films: nieuwste eerst (jaartal, daarna hoogste stream-ID = laatst toegevoegd).
        lib.movies = SortInfo.newestFirst(lib.movies)
        // Dezelfde film uit meerdere categorieën → één titel met versies.
        lib.movies = Library.mergeVersions(lib.movies)
        // Reeksen zoals "Formule 1 - GP23 Abu Dhabi Qualifying" → één titel met onderdelen.
        let (remaining, collections) = Library.collections(from: lib.movies)
        lib.movies = remaining
        // Groepen volgen de al gesorteerde volgorde (geen tweede sortering nodig).
        var sortedGroups: [String: [MediaEntry]] = [:]
        for movie in lib.movies { sortedGroups[movie.group, default: []].append(movie) }
        lib.moviesByGroup = sortedGroups
        lib.moviesAZ = SortInfo.alphabetical(lib.movies) { $0.name }
        var genreOfGroup: [String: [String]] = [:]
        for movie in lib.movies {
            let genres: [String]
            if let known = genreOfGroup[movie.group] {
                genres = known
            } else {
                genres = Genre.detect(in: movie.group)
                genreOfGroup[movie.group] = genres
            }
            for g in genres { lib.movieGenres[g, default: []].append(movie) }
        }

        var newestEpisodeID: [String: Int] = [:]
        for key in order {
            guard let a = acc[key] else { continue }
            newestEpisodeID[key] = a.seasons.values.joined().map { SortInfo.streamID($0.url) }.max() ?? 0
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

        for c in collections {
            newestEpisodeID[c.id] = c.allEpisodes.map { SortInfo.streamID($0.url) }.max() ?? 0
            lib.series.append(c)
            lib.seriesByKey[c.id] = c
            lib.seriesByGroup[c.group, default: []].append(c)
            if seenSeries.insert(c.group).inserted { lib.seriesGroups.append(c.group) }
            for e in c.allEpisodes { lib.byURL[e.url] = e }
        }

        // Series: laatst bijgewerkt (nieuwste aflevering) bovenaan.
        func newer(_ a: Series, _ b: Series) -> Bool { (newestEpisodeID[a.id] ?? 0) > (newestEpisodeID[b.id] ?? 0) }
        lib.series.sort(by: newer)
        for (group, list) in lib.seriesByGroup { lib.seriesByGroup[group] = list.sorted(by: newer) }
        lib.seriesAZ = SortInfo.alphabetical(lib.series) { $0.name }
        return lib
    }

    // MARK: Versies en gebundelde reeksen

    private static let yearTail = try! NSRegularExpression(pattern: "\\s*(?:[-–]\\s*\\d{4}|\\(\\d{4}\\))\\s*$")
    private static let collectionRegex = try! NSRegularExpression(pattern: "^(.{2,50}?)\\s+[-–]\\s+(.+)$")
    private static let sessionRegex = try! NSRegularExpression(pattern: "(?i)\\s*[-–:]?\\s*\\b(free practice\\s*\\d|practice\\s*(?:one|two|three|\\d)|fp\\s*\\d|sprint qualifying|sprint shootout|sprint race|sprint|qualifying|kwalificatie|pre[- ]race|post[- ]race|race|highlights|samenvatting|warm[- ]?up|main card|early prelims|prelims|training\\s*\\d?)\\b.*$")

    static func withoutYear(_ s: String) -> String {
        let ns = s as NSString
        return yearTail.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
    }

    static func mergeVersions(_ movies: [MediaEntry]) -> [MediaEntry] {
        var out: [MediaEntry] = []
        out.reserveCapacity(movies.count)
        var index: [String: Int] = [:]
        for m in movies {
            let key = M3UParser.seriesKey(withoutYear(m.name)) + "|" + String(m.year ?? 0)
            if let i = index[key] {
                var first = out[i]
                first.versions = (first.versions ?? []) + [m]
                out[i] = first
            } else {
                index[key] = out.count
                out.append(m)
            }
        }
        return out
    }

    static func collections(from movies: [MediaEntry]) -> ([MediaEntry], [Series]) {
        func groups(_ re: NSRegularExpression, _ s: String) -> [String]? {
            let ns = s as NSString
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
        var parts: [(prefix: String, sub: String)?] = []
        var count: [String: Int] = [:]
        for m in movies {
            if let g = groups(collectionRegex, withoutYear(m.name)), g.count >= 3,
               g[1].rangeOfCharacter(from: .letters) != nil, g[2].rangeOfCharacter(from: .letters) != nil {
                let part = (prefix: g[1].trimmingCharacters(in: .whitespaces), sub: g[2].trimmingCharacters(in: .whitespaces))
                parts.append(part)
                count[part.prefix.lowercased(), default: 0] += 1
            } else {
                parts.append(nil)
            }
        }

        struct Acc {
            var name: String
            var poster: String?
            var group: String
            var labels: [String] = []
            var raw: [Int: [(MediaEntry, String)]] = [:]
        }
        var accs: [String: Acc] = [:]
        var order: [String] = []
        var rest: [MediaEntry] = []
        for (i, m) in movies.enumerated() {
            guard let part = parts[i], (count[part.prefix.lowercased()] ?? 0) >= 4 else {
                rest.append(m)
                continue
            }
            let key = part.prefix.lowercased()
            if accs[key] == nil {
                accs[key] = Acc(name: part.prefix, poster: m.logo, group: m.group)
                order.append(key)
            }
            var label = ""
            var session = part.sub
            let ns = part.sub as NSString
            if let sm = sessionRegex.firstMatch(in: part.sub, range: NSRange(location: 0, length: ns.length)),
               sm.range.location > 0, sm.range(at: 1).location != NSNotFound {
                label = ns.substring(to: sm.range.location).trimmingCharacters(in: .whitespaces)
                session = ns.substring(from: sm.range(at: 1).location).trimmingCharacters(in: .whitespaces)
            }
            if label.isEmpty { label = "Alles" }
            var acc = accs[key]!
            if acc.poster == nil { acc.poster = m.logo }
            var n = (acc.labels.firstIndex(of: label) ?? -1) + 1
            if n == 0 {
                acc.labels.append(label)
                n = acc.labels.count
            }
            acc.raw[n, default: []].append((m, session))
            accs[key] = acc
        }

        var result: [Series] = []
        for key in order {
            guard let acc = accs[key] else { continue }
            let id = "c-" + M3UParser.seriesKey(acc.name)
            var seasons: [Int: [MediaEntry]] = [:]
            var titles: [Int: String] = [:]
            for (n, list) in acc.raw {
                titles[n] = acc.labels[n - 1]
                let sorted = list.sorted { SortInfo.streamID($0.0.url) < SortInfo.streamID($1.0.url) }
                seasons[n] = sorted.enumerated().map { idx, pair in
                    MediaEntry(name: pair.0.name, url: pair.0.url, logo: pair.0.logo, group: pair.0.group, kind: .episode,
                               seriesName: acc.name, seriesKey: id, season: n, episode: idx + 1, episodeTitle: pair.1,
                               partTitle: titles[n])
                }
            }
            var series = Series(id: id, name: acc.name, poster: acc.poster, group: acc.group,
                                seasons: seasons, seasonNumbers: seasons.keys.sorted())
            series.seasonTitles = titles
            result.append(series)
        }
        return (rest, result)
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
    /// Kinderprofiel (alleen op dit apparaat, wordt niet gesynchroniseerd).
    var kids: Bool? = nil
    /// SHA-256 van de pincode (alleen op dit apparaat).
    var pin: String? = nil

    var isKids: Bool { kids == true }
    var hasPin: Bool { !(pin ?? "").isEmpty }

    static func hashPin(_ code: String) -> String {
        SHA256.hash(data: Data(("kronix:" + code).utf8)).map { String(format: "%02x", $0) }.joined()
    }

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

// MARK: - Sorteren

enum SortInfo {
    private static let maxYear = Calendar.current.component(.year, from: Date()) + 1

    /// Jaartal uit de titel zonder reguliere expressie (snel bij tienduizenden titels).
    /// Herkent "(2021)" overal en een los jaartal aan het eind ("Dune 2021").
    static func year(_ name: String) -> Int? {
        let u = Array(name.utf8)
        let n = u.count
        guard n >= 4 else { return nil }
        func digits(_ i: Int) -> Int? {
            guard i >= 0, i + 4 <= n else { return nil }
            var v = 0
            for k in i..<(i + 4) {
                let c = u[k]
                guard c >= 48 && c <= 57 else { return nil }
                v = v * 10 + Int(c - 48)
            }
            return (v >= 1900 && v <= maxYear) ? v : nil
        }
        // "(jjjj)"
        var i = n - 6
        while i >= 0 {
            if u[i] == 40, u[i + 5] == 41, let y = digits(i + 1) { return y }
            i -= 1
        }
        // los jaartal aan het eind
        var end = n
        while end > 0 && u[end - 1] == 32 { end -= 1 }
        let start = end - 4
        if start >= 0, start == 0 || u[start - 1] == 32, let y = digits(start) { return y }
        return nil
    }

    /// Het nummer in de stream-URL (bij Xtream: hoger = later toegevoegd).
    static func streamID(_ url: String) -> Int {
        var last = Substring(url)
        if let q = last.firstIndex(of: "?") { last = last[..<q] }
        if let slash = last.lastIndex(of: "/") { last = last[last.index(after: slash)...] }
        if let dot = last.firstIndex(of: ".") { last = last[..<dot] }
        return Int(last) ?? 0
    }

    static func newestFirst(_ list: [MediaEntry]) -> [MediaEntry] {
        let keyed = list.map { (entry: $0, year: year($0.name) ?? 0, id: streamID($0.url)) }
        return keyed.sorted { ($0.year, $0.id) > ($1.year, $1.id) }.map { $0.entry }
    }

    /// Sorteert op een vooraf berekende sleutel (veel sneller dan steeds opnieuw vergelijken).
    static func alphabetical<T>(_ list: [T], name: (T) -> String) -> [T] {
        let keyed = list.map { (item: $0, key: name($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)) }
        return keyed.sorted { $0.key < $1.key }.map { $0.item }
    }
}

// MARK: - Genres

struct Genre: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let prefixes: [String]
    let phrases: [String]
    let hue: Double

    static let all: [Genre] = [
        Genre(id: "action", name: "Actie", icon: "flame.fill", prefixes: ["action", "actie"], phrases: [], hue: 0.02),
        Genre(id: "adventure", name: "Avontuur", icon: "map.fill", prefixes: ["adventure", "avontuur"], phrases: [], hue: 0.09),
        Genre(id: "animation", name: "Animatie", icon: "sparkles", prefixes: ["animat", "cartoon", "anime"], phrases: [], hue: 0.14),
        Genre(id: "comedy", name: "Komedie", icon: "face.smiling.fill", prefixes: ["comed", "komedie", "humor"], phrases: [], hue: 0.12),
        Genre(id: "crime", name: "Misdaad", icon: "magnifyingglass", prefixes: ["crime", "misdaad", "criminal"], phrases: [], hue: 0.6),
        Genre(id: "documentary", name: "Documentaire", icon: "camera.fill", prefixes: ["docu"], phrases: [], hue: 0.33),
        Genre(id: "drama", name: "Drama", icon: "theatermasks.fill", prefixes: ["drama"], phrases: [], hue: 0.75),
        Genre(id: "family", name: "Familie", icon: "house.fill", prefixes: ["family", "familie"], phrases: [], hue: 0.38),
        Genre(id: "kids", name: "Kids", icon: "balloon.fill", prefixes: ["kids", "kinder", "jeugd", "children"], phrases: [], hue: 0.48),
        Genre(id: "fantasy", name: "Fantasy", icon: "wand.and.stars", prefixes: ["fantasy"], phrases: [], hue: 0.8),
        Genre(id: "horror", name: "Horror", icon: "moon.stars.fill", prefixes: ["horror"], phrases: [], hue: 0.0),
        Genre(id: "thriller", name: "Thriller", icon: "exclamationmark.triangle.fill", prefixes: ["thriller", "suspense"], phrases: [], hue: 0.97),
        Genre(id: "scifi", name: "Sciencefiction", icon: "atom", prefixes: ["scifi"], phrases: ["sci-fi", "sci fi", "science fiction", "sciencefiction"], hue: 0.55),
        Genre(id: "romance", name: "Romantiek", icon: "heart.fill", prefixes: ["romance", "romantiek", "romantic", "romcom"], phrases: [], hue: 0.92),
        Genre(id: "mystery", name: "Mysterie", icon: "questionmark.circle.fill", prefixes: ["myster"], phrases: [], hue: 0.7),
        Genre(id: "war", name: "Oorlog", icon: "shield.fill", prefixes: ["oorlog"], phrases: [" war ", "war movies", "war films"], hue: 0.1),
        Genre(id: "western", name: "Western", icon: "sun.max.fill", prefixes: ["western"], phrases: [], hue: 0.08),
        Genre(id: "music", name: "Muziek", icon: "music.note", prefixes: ["music", "muziek"], phrases: [], hue: 0.85),
        Genre(id: "sport", name: "Sport", icon: "sportscourt.fill", prefixes: ["sport"], phrases: [], hue: 0.3),
        Genre(id: "biography", name: "Biografie", icon: "person.fill", prefixes: ["biograph", "biografie", "biopic"], phrases: [], hue: 0.18),
        Genre(id: "christmas", name: "Kerst", icon: "gift.fill", prefixes: ["christmas", "kerst", "xmas"], phrases: [], hue: 0.36)
    ]

    static let byID: [String: Genre] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// Welke genres een categorienaam bevat (bijv. "NL | Horror & Thriller" → horror, thriller).
    static func detect(in group: String) -> [String] {
        let lower = " " + group.lowercased() + " "
        let tokens = lower.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        return all.filter { genre in
            tokens.contains { token in genre.prefixes.contains { token.hasPrefix($0) } } ||
                genre.phrases.contains { lower.contains($0) }
        }.map { $0.id }
    }
}
