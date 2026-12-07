import Foundation

/// Een programma uit de tv-gids van de provider.
struct EPGProgram: Identifiable, Hashable {
    let id: String
    let title: String
    let desc: String
    let start: Date
    let end: Date
    /// Terugkijk-URL als de provider dit programma bewaart.
    let archiveURL: String?

    var isNow: Bool { start <= Date() && end > Date() }
    var isPast: Bool { end <= Date() }
    var progress: Double {
        let total = end.timeIntervalSince(start)
        return total > 0 ? min(1, max(0, Date().timeIntervalSince(start) / total)) : 0
    }
}

/// Abonnementsgegevens van de provider.
struct XtreamAccount {
    let status: String
    let expires: Date?
    let maxConnections: String
    let activeConnections: String
    let trial: Bool

    var daysLeft: Int? {
        guard let e = expires else { return nil }
        return Int(ceil(e.timeIntervalSinceNow / 86_400))
    }

    var statusText: String {
        switch status.lowercased() {
        case "active": return "Actief"
        case "expired": return "Verlopen"
        case "banned": return "Geblokkeerd"
        case "disabled": return "Uitgeschakeld"
        default: return status.isEmpty ? "–" : status
        }
    }
}

/// Xtream-API van de provider: tv-gids (nu/straks en per dag), terugkijken en abonnement.
/// Werkt bij providers met links als http://host:poort/live/gebruiker/wachtwoord/123.ts.
final class XtreamService: ObservableObject {
    static let shared = XtreamService()

    /// Korte gids (nu en straks) per zender-URL.
    @Published private(set) var short: [String: [EPGProgram]] = [:]

    private var shortFetched: [String: Date] = [:]
    private var dayCache: [String: (Date, [EPGProgram])] = [:]
    private var pending = Set<String>()
    private var flushTask: Task<Void, Never>?
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 12
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }()

    struct Parts { let base: String; let user: String; let pass: String; let id: String }

    private static let regex = try! NSRegularExpression(
        pattern: "^(https?://[^/]+)/(?:live/|movie/|series/)?([^/]+)/([^/]+)/(\\d+)(?:\\.[A-Za-z0-9]+)?$")

    static func parts(_ url: String) -> Parts? {
        let s = url.trimmingCharacters(in: .whitespaces)
        let ns = s as NSString
        guard let m = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges >= 5 else { return nil }
        return Parts(base: ns.substring(with: m.range(at: 1)), user: ns.substring(with: m.range(at: 2)),
                     pass: ns.substring(with: m.range(at: 3)), id: ns.substring(with: m.range(at: 4)))
    }

    private func api(_ p: Parts, _ extra: [URLQueryItem]) async -> [String: Any]? {
        guard var comps = URLComponents(string: p.base + "/player_api.php") else { return nil }
        comps.queryItems = [URLQueryItem(name: "username", value: p.user), URLQueryItem(name: "password", value: p.pass)] + extra
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("VLC/3.0.20 LibVLC/3.0.20", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj
    }

    private static func b64(_ v: Any?) -> String {
        guard let s = v as? String else { return "" }
        if let d = Data(base64Encoded: s), let t = String(data: d, encoding: .utf8), !t.isEmpty {
            return t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func num(_ v: Any?) -> Double {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) ?? 0 }
        return 0
    }

    // MARK: Nu & straks

    /// Vraag de korte gids aan voor een zender (wordt gebundeld opgehaald).
    @MainActor
    func request(_ url: String) {
        if let t = shortFetched[url], Date().timeIntervalSince(t) < 600 { return }
        guard Self.parts(url) != nil, !pending.contains(url) else { return }
        pending.insert(url)
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    @MainActor
    private func flush() async {
        let urls = Array(pending.prefix(40))
        pending.subtract(urls)
        await withTaskGroup(of: (String, [EPGProgram]).self) { group in
            for u in urls {
                group.addTask { [weak self] in
                    guard let self else { return (u, []) }
                    return (u, await self.fetchShort(u))
                }
            }
            for await (u, progs) in group {
                short[u] = progs
                shortFetched[u] = Date()
            }
        }
        if !pending.isEmpty { await flush() }
    }

    private func fetchShort(_ url: String) async -> [EPGProgram] {
        guard let p = Self.parts(url),
              let obj = await api(p, [URLQueryItem(name: "action", value: "get_short_epg"),
                                      URLQueryItem(name: "stream_id", value: p.id),
                                      URLQueryItem(name: "limit", value: "4")]),
              let list = obj["epg_listings"] as? [[String: Any]] else { return [] }
        return list.compactMap { l in
            let s = Self.num(l["start_timestamp"]), e = Self.num(l["stop_timestamp"])
            let t = Self.b64(l["title"])
            guard !t.isEmpty, e > s, e > Date().timeIntervalSince1970 else { return nil }
            return EPGProgram(id: "\(url)#\(Int(s))", title: t, desc: "", start: Date(timeIntervalSince1970: s),
                              end: Date(timeIntervalSince1970: e), archiveURL: nil)
        }
    }

    @MainActor
    func nowPlaying(_ url: String) -> (now: EPGProgram, next: EPGProgram?)? {
        guard let list = short[url], let i = list.firstIndex(where: { $0.isNow }) else { return nil }
        return (list[i], i + 1 < list.count ? list[i + 1] : nil)
    }

    // MARK: Gids per dag + terugkijken

    @MainActor
    func dayGuide(_ url: String) async -> [EPGProgram] {
        if let c = dayCache[url], Date().timeIntervalSince(c.0) < 600 { return c.1 }
        guard let p = Self.parts(url),
              let obj = await api(p, [URLQueryItem(name: "action", value: "get_simple_data_table"),
                                      URLQueryItem(name: "stream_id", value: p.id)]),
              let list = obj["epg_listings"] as? [[String: Any]] else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [EPGProgram] = []
        for l in list {
            let s = Self.num(l["start_timestamp"]), e = Self.num(l["stop_timestamp"])
            let t = Self.b64(l["title"])
            guard !t.isEmpty, e > s, e > now - 36 * 3600, s < now + 48 * 3600 else { continue }
            var arch: String?
            if e <= now, "\(l["has_archive"] ?? "")" == "1", let st = l["start"] as? String, st.count >= 16 {
                let chars = Array(st)
                let stamp = String(chars[0..<10]) + ":" + String(chars[11..<13]) + "-" + String(chars[14..<16])
                let mins = Int((e - s) / 60) + 2
                let user = p.user.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p.user
                let pass = p.pass.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p.pass
                arch = "\(p.base)/timeshift/\(user)/\(pass)/\(mins)/\(stamp)/\(p.id).ts"
            }
            out.append(EPGProgram(id: "\(url)#\(Int(s))", title: t, desc: Self.b64(l["description"]),
                                  start: Date(timeIntervalSince1970: s), end: Date(timeIntervalSince1970: e), archiveURL: arch))
        }
        out.sort { $0.start < $1.start }
        dayCache[url] = (Date(), out)
        return out
    }

    // MARK: Abonnement

    func account(for url: String) async -> XtreamAccount? {
        guard let p = Self.parts(url), let obj = await api(p, []),
              let ui = obj["user_info"] as? [String: Any] else { return nil }
        func str(_ k: String) -> String {
            if let s = ui[k] as? String { return s }
            if let n = ui[k] as? NSNumber { return n.stringValue }
            return ""
        }
        let exp = Self.num(ui["exp_date"])
        return XtreamAccount(status: str("status"), expires: exp > 0 ? Date(timeIntervalSince1970: exp) : nil,
                             maxConnections: str("max_connections"), activeConnections: str("active_cons"),
                             trial: str("is_trial") == "1")
    }

    // MARK: Hulp

    /// Maak een afspeelbaar item voor terugkijken.
    static func catchUpEntry(channel: MediaEntry, program: EPGProgram) -> MediaEntry? {
        guard let url = program.archiveURL else { return nil }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return MediaEntry(name: "\(channel.name) · \(program.title)", url: url, logo: channel.logo,
                          group: "Terugkijken · \(f.string(from: program.start))–\(f.string(from: program.end))",
                          kind: .live, seriesName: nil, seriesKey: nil, season: nil, episode: nil, episodeTitle: nil)
    }

    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    static func dayLabel(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Vandaag" }
        if cal.isDateInYesterday(d) { return "Gisteren" }
        if cal.isDateInTomorrow(d) { return "Morgen" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "nl_NL")
        f.dateFormat = "EEEE d MMMM"
        return f.string(from: d).capitalized
    }
}

/// Lokale voorkeuren per profiel: laatst bekeken zenders en verborgen categorieën.
final class LocalPrefs: ObservableObject {
    static let shared = LocalPrefs()

    @Published private(set) var recent: [String] = []
    @Published private(set) var hidden: Set<String> = []
    private var profile = "default"

    func use(profile id: UUID?) {
        let p = id?.uuidString ?? "default"
        guard p != profile || recent.isEmpty && hidden.isEmpty else { return }
        profile = p
        let d = UserDefaults.standard
        recent = d.stringArray(forKey: "kx.recent.\(p)") ?? []
        hidden = Set(d.stringArray(forKey: "kx.hidden.\(p)") ?? [])
    }

    func pushRecent(_ url: String) {
        var r = recent.filter { $0 != url }
        r.insert(url, at: 0)
        recent = Array(r.prefix(16))
        UserDefaults.standard.set(recent, forKey: "kx.recent.\(profile)")
    }

    /// kind: "l" (live), "m" (films), "s" (series)
    func isHidden(_ group: String, _ kind: String) -> Bool { hidden.contains(kind + ":" + group) }

    func setHidden(_ group: String, _ kind: String, _ on: Bool) {
        if on { hidden.insert(kind + ":" + group) } else { hidden.remove(kind + ":" + group) }
        UserDefaults.standard.set(Array(hidden), forKey: "kx.hidden.\(profile)")
    }

    func visible(_ groups: [String], _ kind: String) -> [String] {
        hidden.isEmpty ? groups : groups.filter { !isHidden($0, kind) }
    }
}
