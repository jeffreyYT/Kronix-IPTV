import Foundation

enum M3UParser {
    private static let attrRegex = try! NSRegularExpression(pattern: #"([A-Za-z0-9_\-]+)\s*=\s*"([^"]*)""#)
    private static let episodeRegex = try! NSRegularExpression(
        pattern: #"^(.*?)[\s\.\-_|:\[\(]*\b[Ss](\d{1,3})[\s\.\-_]*[Ee](\d{1,4})\b(.*)$"#)
    private static let altEpisodeRegex = try! NSRegularExpression(
        pattern: #"^(.*?)[\s\.\-_|:\[\(]*\b(\d{1,2})[xX](\d{1,3})\b(.*)$"#)
    private static let vodExtensions: Set<String> = ["mp4", "mkv", "avi", "mov", "m4v", "wmv", "flv", "webm", "mpg", "mpeg"]
    private static let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-._|:,"))

    struct EpisodeInfo {
        let series: String
        let season: Int
        let episode: Int
        let rest: String
    }

    static func looksLikePlaylist(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        return head.contains("#EXTM3U") || head.contains("#EXTINF")
    }

    static func decode(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    static func parse(_ text: String) -> [MediaEntry] {
        var result: [MediaEntry] = []
        var info: String?
        var extGroup: String?

        text.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return }
            if line.hasPrefix("#EXTINF") {
                info = line
                return
            }
            if line.hasPrefix("#EXTGRP:") {
                extGroup = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                return
            }
            if line.hasPrefix("#") { return }
            guard let inf = info else { return }
            info = nil
            result.append(M3UParser.makeEntry(info: inf, url: line, extGroup: extGroup))
            extGroup = nil
        }
        return result
    }

    private static func makeEntry(info: String, url: String, extGroup: String?) -> MediaEntry {
        let (attrPart, rawTitle) = splitInfo(info)
        let attrs = attributes(in: attrPart)
        let rawName = rawTitle.isEmpty ? (attrs["tvg-name"] ?? "Onbekend") : rawTitle
        let tagless = DisplayName.stripTags(rawName)
        let title = DisplayName.clean(tagless)

        var group = attrs["group-title"] ?? ""
        if group.isEmpty { group = extGroup ?? "" }
        group = group.isEmpty ? "Overig" : DisplayName.cleanGroup(group)

        var logo = attrs["tvg-logo"]
        if logo?.isEmpty == true { logo = nil }

        let lowerURL = url.lowercased()
        let ext = pathExtension(of: lowerURL)
        let ep = parseEpisode(tagless)

        let kind: ContentKind
        if lowerURL.contains("/series/") {
            kind = .episode
        } else if lowerURL.contains("/movie/") || lowerURL.contains("/movies/") {
            kind = .movie
        } else if lowerURL.contains("/live/") {
            kind = .live
        } else if ep != nil && vodExtensions.contains(ext) {
            kind = .episode
        } else if vodExtensions.contains(ext) {
            kind = .movie
        } else {
            kind = .live
        }

        guard kind == .episode else {
            return MediaEntry(name: title, url: url, logo: logo, group: group, kind: kind,
                              seriesName: nil, seriesKey: nil, season: nil, episode: nil, episodeTitle: nil)
        }

        let seriesName = DisplayName.clean((ep?.series).flatMap { $0.isEmpty ? nil : $0 } ?? title)
        let rest = DisplayName.clean(ep?.rest ?? "")
        return MediaEntry(name: title, url: url, logo: logo, group: group, kind: .episode,
                          seriesName: seriesName, seriesKey: seriesKey(seriesName),
                          season: ep?.season ?? 1, episode: ep?.episode,
                          episodeTitle: rest.isEmpty ? nil : rest)
    }

    static func parseEpisode(_ title: String) -> EpisodeInfo? {
        let ns = title as NSString
        let range = NSRange(location: 0, length: ns.length)
        for regex in [episodeRegex, altEpisodeRegex] {
            guard let m = regex.firstMatch(in: title, range: range), m.numberOfRanges >= 5 else { continue }
            func group(_ i: Int) -> String {
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            let series = clean(group(1))
            return EpisodeInfo(series: series.isEmpty ? title : series,
                               season: Int(group(2)) ?? 1,
                               episode: Int(group(3)) ?? 0,
                               rest: clean(group(4)))
        }
        return nil
    }

    static func seriesKey(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        let key = String(folded.filter { $0.isLetter || $0.isNumber })
        return key.isEmpty ? name : key
    }

    private static func clean(_ s: String) -> String {
        var text = s
        // "Game.of.Thrones" → "Game of Thrones"
        if !text.contains(" ") && (text.contains(".") || text.contains("_")) {
            text = text.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        }
        return text.trimmingCharacters(in: trimSet)
    }

    private static func splitInfo(_ s: String) -> (String, String) {
        var inQuotes = false
        var idx = s.startIndex
        while idx < s.endIndex {
            let c = s[idx]
            if c == "\"" {
                inQuotes.toggle()
            } else if c == "," && !inQuotes {
                let title = String(s[s.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                return (String(s[..<idx]), title)
            }
            idx = s.index(after: idx)
        }
        return (s, "")
    }

    private static func attributes(in s: String) -> [String: String] {
        var dict: [String: String] = [:]
        let ns = s as NSString
        for m in attrRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            dict[ns.substring(with: m.range(at: 1)).lowercased()] = ns.substring(with: m.range(at: 2))
        }
        return dict
    }

    private static func pathExtension(of url: String) -> String {
        var path = Substring(url)
        if let q = path.firstIndex(of: "?") { path = path[..<q] }
        if let slash = path.lastIndex(of: "/") { path = path[path.index(after: slash)...] }
        guard let dot = path.lastIndex(of: ".") else { return "" }
        let ext = path[path.index(after: dot)...]
        return ext.count <= 5 ? String(ext) : ""
    }
}

/// Maakt namen van providers leesbaar: haalt tags als "NL |", "[EN]", "ALL -", "4K", "FHD:" weg
/// en zet namen die helemaal in hoofdletters staan om naar normale schrijfwijze.
enum DisplayName {
    private static let tags = "NL|EN|UK|US|USA|DE|FR|ES|IT|TR|AR|PL|PT|BE|VL|NF|ALL|MULTI|VOD|SD|HD|FHD|UHD|4K|8K|HEVC|H265|AMZ|DSNP|ATV|SERIES|SERIE|MOVIES|MOVIE|FILMS|FILM"
    private static let prefixRegex = try! NSRegularExpression(
        pattern: "^(?:\\s*(?:[\\[\\(|]\\s*(?:\(tags))\\s*[\\]\\)|]|(?:\(tags))\\s*[|:\\-•»])\\s*[|:\\-•»]?\\s*)+")
    private static let suffixTags = "NL|EN|DE|FR|ES|IT|TR|PL|MULTI|SD|HD|FHD|UHD|4K|HEVC"
    private static let suffixRegex = try! NSRegularExpression(
        pattern: "\\s*[\\[\\(|]\\s*(?:\(suffixTags))\\s*[\\]\\)|]?\\s*$")

    /// Alleen tags weghalen (gebruikt vóór het herkennen van seizoen/aflevering).
    static func stripTags(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = strip(prefixRegex, from: text)
        text = strip(suffixRegex, from: text)
        text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-|:•»")))
        return text.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }

    static func clean(_ raw: String) -> String {
        prettifyCaps(stripTags(raw))
    }

    static func cleanGroup(_ raw: String) -> String {
        let cleaned = clean(raw.replacingOccurrences(of: "|", with: " ").replacingOccurrences(of: "_", with: " "))
        let collapsed = cleaned.split(separator: " ").joined(separator: " ")
        return collapsed.isEmpty ? raw : collapsed
    }

    private static func strip(_ regex: NSRegularExpression, from text: String) -> String {
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
    }

    private static let acronyms: Set<String> = ["FBI", "CSI", "NCIS", "USA", "UK", "US", "TV", "BBC", "HBO", "NBA", "NFL",
                                                 "UFC", "MMA", "WWE", "CNN", "CIA", "SWAT", "SVU", "MTV", "NYC", "LA", "NY",
                                                 "DC", "II", "III", "IV", "VI", "VII", "VIII", "IX", "XI", "XII", "NPO", "RTL", "SBS"]

    /// "BREAKING BAD" → "Breaking Bad"; bekende afkortingen (FBI, CSI, NCIS) blijven in hoofdletters.
    private static func prettifyCaps(_ text: String) -> String {
        let letters = text.filter { $0.isLetter }
        guard letters.count > 3, letters.allSatisfy({ !$0.isLowercase }) else { return text }
        return text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let w = String(word)
            let bare = w.trimmingCharacters(in: CharacterSet.letters.inverted)
            if acronyms.contains(bare) { return w }
            return w.prefix(1).uppercased() + w.dropFirst().lowercased()
        }.joined(separator: " ")
    }
}
