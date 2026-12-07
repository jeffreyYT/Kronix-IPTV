import Foundation

enum M3UParser {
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

    private struct RawItem {
        let info: String
        let url: String
        let extGroup: String?
    }

    private static let extinf = Array("#EXTINF".utf8)
    private static let extgrp = Array("#EXTGRP:".utf8)

    /// Snel inlezen: eerst regels splitsen op byte-niveau, daarna parallel verwerken op alle kernen.
    static func parse(_ data: Data) -> [MediaEntry] {
        let bytes = [UInt8](data)
        let n = bytes.count
        var items: [RawItem] = []
        items.reserveCapacity(n / 200)
        var info: String?
        var extGroup: String?
        var lineStart = 0
        var i = 0

        func hasPrefix(_ p: [UInt8], _ s: Int, _ e: Int) -> Bool {
            guard e - s >= p.count else { return false }
            for k in 0..<p.count where bytes[s + k] != p[k] { return false }
            return true
        }

        while i <= n {
            if i == n || bytes[i] == 10 {
                var s = lineStart
                var e = i
                while s < e && (bytes[s] == 32 || bytes[s] == 9 || bytes[s] == 13 || bytes[s] == 0xEF || bytes[s] == 0xBB || bytes[s] == 0xBF) { s += 1 }
                while e > s && (bytes[e - 1] == 32 || bytes[e - 1] == 9 || bytes[e - 1] == 13) { e -= 1 }
                if e > s {
                    if bytes[s] == 35 { // '#'
                        if hasPrefix(extinf, s, e) {
                            info = String(decoding: bytes[s..<e], as: UTF8.self)
                        } else if hasPrefix(extgrp, s, e) {
                            extGroup = String(decoding: bytes[(s + extgrp.count)..<e], as: UTF8.self)
                                .trimmingCharacters(in: .whitespaces)
                        }
                    } else if let inf = info {
                        items.append(RawItem(info: inf, url: String(decoding: bytes[s..<e], as: UTF8.self), extGroup: extGroup))
                        info = nil
                        extGroup = nil
                    }
                }
                lineStart = i + 1
            }
            i += 1
        }

        let all = items
        let count = all.count
        guard count > 0 else { return [] }
        let chunks = max(1, min(ProcessInfo.processInfo.activeProcessorCount * 3, count / 1500 + 1))
        let size = (count + chunks - 1) / chunks
        var results = [[MediaEntry]](repeating: [], count: chunks)
        results.withUnsafeMutableBufferPointer { buffer in
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                let lo = c * size
                let hi = min(count, lo + size)
                guard lo < hi else { return }
                var local: [MediaEntry] = []
                local.reserveCapacity(hi - lo)
                var groupCache: [String: String] = [:]
                for k in lo..<hi {
                    let item = all[k]
                    local.append(M3UParser.makeEntry(info: item.info, url: item.url, extGroup: item.extGroup, groupCache: &groupCache))
                }
                buffer[c] = local
            }
        }
        return results.flatMap { $0 }
    }

    private static func makeEntry(info: String, url: String, extGroup: String?, groupCache: inout [String: String]) -> MediaEntry {
        let (attrPart, rawTitle) = splitInfo(info)
        let attrs = attributes(in: attrPart)
        let rawName = rawTitle.isEmpty ? (attrs["tvg-name"] ?? "Onbekend") : rawTitle
        let tagless = DisplayName.stripTags(rawName)
        let title = DisplayName.prettify(tagless)

        var rawGroup = attrs["group-title"] ?? ""
        if rawGroup.isEmpty { rawGroup = extGroup ?? "" }
        let group: String
        if rawGroup.isEmpty {
            group = "Overig"
        } else if let cached = groupCache[rawGroup] {
            group = cached
        } else {
            let cleaned = DisplayName.cleanGroup(rawGroup)
            groupCache[rawGroup] = cleaned
            group = cleaned
        }

        var logo = attrs["tvg-logo"]
        if logo?.isEmpty == true { logo = nil }

        let lowerURL = url.lowercased()
        let ext = pathExtension(of: lowerURL)
        let isVod = vodExtensions.contains(ext)

        let kind: ContentKind
        var ep: EpisodeInfo?
        if lowerURL.contains("/series/") {
            kind = .episode
            ep = parseEpisode(tagless)
        } else if lowerURL.contains("/movie/") || lowerURL.contains("/movies/") {
            kind = .movie
        } else if lowerURL.contains("/live/") || !isVod {
            kind = .live
        } else if let found = parseEpisode(tagless) {
            kind = .episode
            ep = found
        } else {
            kind = .movie
        }

        guard kind == .episode else {
            var name = title
            // "Until Dawn - 2025" → "Until Dawn (2025)"
            if kind == .movie, let m = dashYear.firstMatch(in: title, range: NSRange(location: 0, length: (title as NSString).length)) {
                let ns = title as NSString
                name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces) + " (" + ns.substring(with: m.range(at: 2)) + ")"
            }
            return MediaEntry(name: name, url: url, logo: logo, group: group, kind: kind,
                              seriesName: nil, seriesKey: nil, season: nil, episode: nil, episodeTitle: nil)
        }

        let seriesName = DisplayName.clean(cleanSeriesTitle((ep?.series).flatMap { $0.isEmpty ? nil : $0 } ?? title))
        let rest = DisplayName.clean(ep?.rest ?? "")
        return MediaEntry(name: title, url: url, logo: logo, group: group, kind: .episode,
                          seriesName: seriesName, seriesKey: seriesKey(seriesName),
                          season: ep?.season ?? 1, episode: ep?.episode,
                          episodeTitle: rest.isEmpty ? nil : rest)
    }

    private static let dashYear = try! NSRegularExpression(pattern: "^(.+?)\\s+[-–]\\s+((?:19|20)\\d{2})$")
    private static let bracketTag = try! NSRegularExpression(pattern: "\\[[^\\]]{1,8}\\]|\\(\\+\\)")
    private static let seasonToken = try! NSRegularExpression(pattern: "(?i)\\b(?:s\\d{1,3}|seizoen\\s*\\d{1,3}|season\\s*\\d{1,3}|staffel\\s*\\d{1,3}|sezon\\s*\\d{1,3})\\b")

    /// Haalt seizoensaanduidingen en herhalingen uit een serienaam, zodat alle seizoenen samen één serie vormen.
    /// "Ik mis je (2024) S11 [NL] Ik mis je (2024)" → "Ik mis je (2024)".
    static func cleanSeriesTitle(_ s: String) -> String {
        var t = s
        for re in [bracketTag, seasonToken] {
            t = re.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: " ")
        }
        var words = t.split(separator: " ").map(String.init)
        var k = words.count / 2
        while k >= 1 {
            if 2 * k <= words.count && 2 * k >= words.count - 1
                && words[0..<k].joined(separator: " ").lowercased() == words[k..<(2 * k)].joined(separator: " ").lowercased() {
                words = Array(words[0..<k])
                break
            }
            k -= 1
        }
        let out = words.joined(separator: " ").trimmingCharacters(in: trimSet)
        return out.isEmpty ? s : out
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

    /// Leest key="waarde"-paren zonder reguliere expressies (veel sneller bij grote lijsten).
    private static func attributes(in s: String) -> [String: String] {
        var dict: [String: String] = [:]
        var rest = Substring(s)
        while let eq = rest.range(of: "=\"") {
            let before = rest[..<eq.lowerBound]
            let keyStart = before.lastIndex(where: { $0 == " " || $0 == "\t" || $0 == ":" || $0 == "," })
                .map { before.index(after: $0) } ?? before.startIndex
            let key = before[keyStart...].trimmingCharacters(in: .whitespaces).lowercased()
            let valueStart = eq.upperBound
            guard let close = rest[valueStart...].firstIndex(of: "\"") else { break }
            if !key.isEmpty { dict[key] = String(rest[valueStart..<close]) }
            rest = rest[rest.index(after: close)...]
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
    private static let separatorChars: Set<Character> = ["|", ":", "-", "]", ")", "•", "»"]
    private static let bracketChars: Set<Character> = ["[", "(", "|"]

    static func stripTags(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Snelle voorcontrole: alleen de (dure) regex draaien als er een scheidingsteken in de buurt staat.
        if text.prefix(12).contains(where: { separatorChars.contains($0) }) {
            text = strip(prefixRegex, from: text)
        }
        if text.suffix(10).contains(where: { bracketChars.contains($0) }) {
            text = strip(suffixRegex, from: text)
        }
        text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-|:•»")))
        return text.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }

    static func clean(_ raw: String) -> String {
        prettifyCaps(stripTags(raw))
    }

    /// Alleen hoofdletters netjes maken (voor tekst waar de tags al af zijn).
    static func prettify(_ text: String) -> String {
        prettifyCaps(text)
    }

    static func cleanGroup(_ raw: String) -> String {
        // Eerst tags als "NL |" weghalen, daarna pas scheidingstekens vervangen.
        let cleaned = prettifyCaps(stripTags(raw).replacingOccurrences(of: "|", with: " ").replacingOccurrences(of: "_", with: " "))
        let collapsed = cleaned.split(separator: " ").joined(separator: " ")
        return collapsed.isEmpty ? raw : collapsed
    }

    private static func strip(_ regex: NSRegularExpression, from text: String) -> String {
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
    }

    private static let acronyms: Set<String> = ["FBI", "CSI", "NCIS", "USA", "UK", "US", "TV", "BBC", "HBO", "NBA", "NFL",
                                                 "UFC", "MMA", "WWE", "CNN", "CIA", "SWAT", "SVU", "MTV", "NYC", "LA", "NY",
                                                 "DC", "II", "III", "IV", "VI", "VII", "VIII", "IX", "XI", "XII", "NPO", "RTL", "SBS",
                                                 "SD", "HD", "FHD", "UHD", "4K", "8K", "HEVC", "HDR", "ESPN", "AMC"]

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
