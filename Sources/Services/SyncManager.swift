import Foundation
import CryptoKit
import UIKit

// MARK: - Sync-document (gelijk aan de Windows-app)
//
// code "KX-XXXXX-XXXXX-XXXXX-XXXXX" → genormaliseerd: hoofdletters, alleen A-Z0-9, begint met KX
// id      = hex(SHA256("kronix-sync-id:" + code))[0..32]
// write   = hex(SHA256("kronix-sync-write:" + code))
// sleutel = SHA256("kronix-sync-key:" + code); AES-256-GCM; data = base64(nonce12 ‖ ciphertext ‖ tag16)
// Samenvoegen per onderdeel: de nieuwste tijdstempel (t, in ms) wint; voortgang: de nieuwste "u" wint.

protocol SyncEntry: Codable, Equatable {
    var t: Double? { get set }
    var del: Bool? { get set }
    func sameContent(as other: Self) -> Bool
}

struct SProfile: SyncEntry {
    var name: String
    var emoji: String
    var color: Int
    var t: Double?
    var del: Bool?
    func sameContent(as o: SProfile) -> Bool { name == o.name && emoji == o.emoji && color == o.color }
}

struct SPlaylist: SyncEntry {
    var name: String
    var t: Double?
    var del: Bool?
    func sameContent(as o: SPlaylist) -> Bool { name == o.name }
}

struct SFav: SyncEntry {
    var on: Bool?
    var t: Double?
    var del: Bool?
    func sameContent(as o: SFav) -> Bool { true }
}

struct SSeason: SyncEntry {
    var a: String
    var s: String
    var t: Double?
    var del: Bool?

    init(a: String, s: String, t: Double? = nil, del: Bool? = nil) {
        self.a = a; self.s = s; self.t = t; self.del = del
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        a = ((try? c.decodeIfPresent(String.self, forKey: .a)) ?? nil) ?? "automatic"
        s = ((try? c.decodeIfPresent(String.self, forKey: .s)) ?? nil) ?? "automatic"
        t = (try? c.decodeIfPresent(Double.self, forKey: .t)) ?? nil
        del = (try? c.decodeIfPresent(Bool.self, forKey: .del)) ?? nil
    }
    func sameContent(as o: SSeason) -> Bool { a == o.a && s == o.s }
}

struct SSettings: SyncEntry {
    var autoNext: Bool
    var audio: String
    var subtitle: String
    var subScale: Double
    var subColor: String
    var subBg: String
    var hideAdult: Bool
    var t: Double?
    var del: Bool?

    init(autoNext: Bool, audio: String, subtitle: String, subScale: Double, subColor: String, subBg: String, hideAdult: Bool) {
        self.autoNext = autoNext; self.audio = audio; self.subtitle = subtitle; self.subScale = subScale
        self.subColor = subColor; self.subBg = subBg; self.hideAdult = hideAdult
    }

    /// Ruimhartig inlezen: ontbrekende velden krijgen de standaardwaarde.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func str(_ k: CodingKeys, _ d: String) -> String { ((try? c.decodeIfPresent(String.self, forKey: k)) ?? nil) ?? d }
        autoNext = ((try? c.decodeIfPresent(Bool.self, forKey: .autoNext)) ?? nil) ?? true
        audio = str(.audio, "automatic")
        subtitle = str(.subtitle, "automatic")
        subScale = ((try? c.decodeIfPresent(Double.self, forKey: .subScale)) ?? nil) ?? 100
        subColor = str(.subColor, "white")
        subBg = str(.subBg, "clear")
        hideAdult = ((try? c.decodeIfPresent(Bool.self, forKey: .hideAdult)) ?? nil) ?? false
        t = (try? c.decodeIfPresent(Double.self, forKey: .t)) ?? nil
        del = (try? c.decodeIfPresent(Bool.self, forKey: .del)) ?? nil
    }

    func sameContent(as o: SSettings) -> Bool {
        autoNext == o.autoNext && audio == o.audio && subtitle == o.subtitle && subScale == o.subScale
            && subColor == o.subColor && subBg == o.subBg && hideAdult == o.hideAdult
    }
}

struct SProg: Codable, Equatable {
    var t: Double
    var d: Double
    var u: Double
}

struct SData: Codable, Equatable {
    var fav: [String: SFav]?
    var prog: [String: SProg]?
    var season: [String: SSeason]?
    var set: SSettings?
}

struct SyncDoc: Codable, Equatable {
    var v: Int = 1
    var profiles: [String: SProfile] = [:]
    var playlists: [String: SPlaylist] = [:]
    var data: [String: SData] = [:]
}

enum SyncMerge {
    static func stamp<E: SyncEntry>(_ cur: [String: E], _ shadow: [String: E]?, now: Double) -> [String: E] {
        var out: [String: E] = [:]
        for (k, v) in cur {
            var e = v
            if let o = shadow?[k], o.del != true, v.sameContent(as: o) { e.t = o.t } else { e.t = now }
            e.del = nil
            out[k] = e
        }
        for (k, o) in shadow ?? [:] where cur[k] == nil {
            if o.del == true {
                out[k] = o
            } else {
                var e = o
                e.del = true
                e.t = now
                out[k] = e
            }
        }
        return out
    }

    static func lww<E: SyncEntry>(_ a: E?, _ b: E?) -> E? {
        guard let a else { return b }
        guard let b else { return a }
        return (b.t ?? 0) >= (a.t ?? 0) ? b : a
    }

    static func merge<E: SyncEntry>(_ a: [String: E]?, _ b: [String: E]?) -> [String: E] {
        var out: [String: E] = [:]
        for k in Set((a ?? [:]).keys).union((b ?? [:]).keys) {
            out[k] = lww(a?[k], b?[k])
        }
        return out
    }

    static func mergeProg(_ a: [String: SProg]?, _ b: [String: SProg]?) -> [String: SProg] {
        var out = a ?? [:]
        for (u, p) in b ?? [:] where out[u] == nil || p.u > out[u]!.u { out[u] = p }
        return out
    }

    static func stampDoc(_ cur: SyncDoc, shadow: SyncDoc?, now: Double) -> SyncDoc {
        var doc = SyncDoc()
        doc.profiles = stamp(cur.profiles, shadow?.profiles, now: now)
        doc.playlists = stamp(cur.playlists, shadow?.playlists, now: now)
        for id in Set(cur.data.keys).union((shadow?.data ?? [:]).keys) {
            let o = shadow?.data[id]
            guard let c = cur.data[id] else {
                if let o { doc.data[id] = o }
                continue
            }
            var set = c.set
            if var s = set {
                if let os = o?.set, s.sameContent(as: os) { s.t = os.t } else { s.t = now }
                set = s
            }
            doc.data[id] = SData(fav: stamp(c.fav ?? [:], o?.fav, now: now),
                                 prog: mergeProg(o?.prog, c.prog),
                                 season: stamp(c.season ?? [:], o?.season, now: now),
                                 set: set)
        }
        return doc
    }

    /// Dubbele profielen (zelfde naam en emoji, bijv. twee keer "Ik" na het koppelen) samenvoegen.
    /// Het profiel met de laagste id blijft over, zodat alle apparaten dezelfde keuze maken.
    static func dedupeProfiles(_ doc: inout SyncDoc, now: Double) -> [String: String] {
        var groups: [String: [String]] = [:]
        for (id, p) in doc.profiles where p.del != true {
            let key = p.name.trimmingCharacters(in: .whitespaces).lowercased() + "|" + p.emoji
            groups[key, default: []].append(id)
        }
        var remap: [String: String] = [:]
        for ids in groups.values where ids.count > 1 {
            let sorted = ids.sorted()
            let keep = sorted[0]
            for id in sorted.dropFirst() {
                let x = doc.data[keep], y = doc.data[id]
                doc.data[keep] = SData(fav: merge(x?.fav, y?.fav), prog: mergeProg(x?.prog, y?.prog),
                                       season: merge(x?.season, y?.season), set: lww(y?.set, x?.set))
                doc.data[id] = nil
                if var p = doc.profiles[id] {
                    p.del = true
                    p.t = now
                    doc.profiles[id] = p
                }
                remap[id] = keep
            }
        }
        return remap
    }

    static func mergeDocs(_ a: SyncDoc, _ b: SyncDoc?) -> SyncDoc {
        guard let b else { return a }
        var out = SyncDoc()
        out.profiles = merge(a.profiles, b.profiles)
        out.playlists = merge(a.playlists, b.playlists)
        for id in Set(a.data.keys).union(b.data.keys) {
            let x = a.data[id], y = b.data[id]
            out.data[id] = SData(fav: merge(x?.fav, y?.fav), prog: mergeProg(x?.prog, y?.prog),
                                 season: merge(x?.season, y?.season), set: lww(x?.set, y?.set))
        }
        return out
    }
}

// MARK: - SyncManager

final class SyncManager: ObservableObject {
    static let shared = SyncManager()
    static let defaultServer = "https://sync.kronixhosting.nl/sync.php"
    private static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    @Published private(set) var enabled: Bool
    @Published private(set) var code: String
    @Published private(set) var server: String
    @Published private(set) var lastSync: Date?
    @Published private(set) var isSyncing = false
    @Published private(set) var statusText = ""
    @Published private(set) var statusIsError = false

    private weak var library: LibraryStore?
    private weak var userData: UserDataStore?
    private weak var profiles: ProfileStore?
    private let defaults = UserDefaults.standard
    private let shadowURL: URL
    private var soonWork: DispatchWorkItem?
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: "sync.enabled")
        code = d.string(forKey: "sync.code") ?? ""
        server = d.string(forKey: "sync.server") ?? SyncManager.defaultServer
        lastSync = d.object(forKey: "sync.last") as? Date
        shadowURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sync-shadow.json")
    }

    func configure(library: LibraryStore, userData: UserDataStore, profiles: ProfileStore) {
        self.library = library
        self.userData = userData
        self.profiles = profiles
    }

    // MARK: Code & sleutels

    static func normalize(_ code: String) -> String {
        var n = code.uppercased().filter { ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") }
        if !n.hasPrefix("KX") { n = "KX" + n }
        return n
    }

    static func pretty(_ code: String) -> String {
        let n = Array(normalize(code).dropFirst(2))
        var groups: [String] = []
        var i = 0
        while i < n.count {
            groups.append(String(n[i..<min(i + 5, n.count)]))
            i += 5
        }
        return "KX-" + groups.joined(separator: "-")
    }

    static func newCode() -> String {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return pretty("KX" + String(bytes.map { alphabet[Int($0) % 32] }))
    }

    private struct Keys {
        let id: String
        let write: String
        let key: SymmetricKey
    }

    private func keys() -> Keys {
        let n = Self.normalize(code)
        func sha(_ s: String) -> Data { Data(SHA256.hash(data: Data(s.utf8))) }
        func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
        return Keys(id: String(hex(sha("kronix-sync-id:" + n)).prefix(32)),
                    write: hex(sha("kronix-sync-write:" + n)),
                    key: SymmetricKey(data: sha("kronix-sync-key:" + n)))
    }

    var link: String {
        let s = server.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? server
        return "kronixsync://\(Self.pretty(code))?s=\(s)"
    }

    /// Leest een gescande QR-code of ingeplakte link uit de Windows-app.
    static func parse(_ text: String) -> (code: String, server: String?)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("kronixsync://") {
            let rest = String(trimmed.dropFirst("kronixsync://".count))
            let parts = rest.split(separator: "?", maxSplits: 1).map(String.init)
            var server: String?
            if parts.count > 1 {
                for pair in parts[1].split(separator: "&") {
                    let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                    if kv.count == 2, kv[0] == "s" { server = kv[1].removingPercentEncoding }
                }
            }
            return (pretty(parts[0]), server)
        }
        let n = normalize(trimmed)
        return n.count >= 22 ? (pretty(n), nil) : nil
    }

    // MARK: Instellen

    func start(newCode: String, server: String, completion: @escaping (Bool) -> Void) {
        let previous = (enabled, code, self.server)
        enabled = true
        code = Self.pretty(newCode)
        self.server = server.isEmpty ? Self.defaultServer : server
        try? FileManager.default.removeItem(at: shadowURL)
        saveConfig()
        sync(manual: true) { ok in
            if !ok {
                (self.enabled, self.code, self.server) = previous
                self.saveConfig()
            }
            completion(ok)
        }
    }

    func disable() {
        enabled = false
        code = ""
        lastSync = nil
        statusText = ""
        try? FileManager.default.removeItem(at: shadowURL)
        saveConfig()
        timer?.invalidate()
    }

    private func saveConfig() {
        defaults.set(enabled, forKey: "sync.enabled")
        defaults.set(code, forKey: "sync.code")
        defaults.set(server, forKey: "sync.server")
        defaults.set(lastSync, forKey: "sync.last")
    }

    // MARK: Automatisch

    func startAutoSync() {
        timer?.invalidate()
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.sync() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        syncSoon(delay: 2)
    }

    func syncSoon(delay: Double = 3) {
        guard enabled else { return }
        soonWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sync() }
        soonWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Bij naar de achtergrond gaan: iOS geeft ons nog even tijd om af te ronden.
    func syncInBackground() {
        guard enabled else { return }
        var task: UIBackgroundTaskIdentifier = .invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "kronix-sync") {
            UIApplication.shared.endBackgroundTask(task)
        }
        sync { _ in UIApplication.shared.endBackgroundTask(task) }
    }

    // MARK: Synchroniseren

    func sync(manual: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard enabled, !isSyncing, !code.isEmpty else {
            completion?(false)
            return
        }
        isSyncing = true
        statusText = "Synchroniseren…"
        statusIsError = false
        userData?.flushProgress()
        Task {
            let result = await self.performSync()
            await MainActor.run {
                self.isSyncing = false
                switch result {
                case .success:
                    self.lastSync = Date()
                    self.saveConfig()
                    let f = DateFormatter()
                    f.locale = Locale(identifier: "nl_NL")
                    f.timeStyle = .short
                    self.statusText = "Gesynchroniseerd om \(f.string(from: Date()))"
                    self.statusIsError = false
                    if manual { Haptics.success() }
                    completion?(true)
                case .failure(let error):
                    self.statusText = error.localizedDescription
                    self.statusIsError = true
                    if manual { Haptics.error() }
                    completion?(false)
                }
            }
        }
    }

    private struct SyncError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private struct ServerDoc: Decodable {
        let version: Int
        let data: String
    }

    private func performSync() async -> Result<Void, Error> {
        let k = keys()
        guard let url = URL(string: "\(server)?id=\(k.id)") else {
            return .failure(SyncError(message: "Ongeldig adres van de sync-server."))
        }
        do {
            for _ in 0..<4 {
                // 1. Ophalen
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
                req.httpMethod = "GET"
                let (data, response) = try await URLSession.shared.data(for: req)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                var remote: SyncDoc?
                var version = 0
                if status == 200 {
                    let doc = try JSONDecoder().decode(ServerDoc.self, from: data)
                    version = doc.version
                    guard let raw = Data(base64Encoded: doc.data),
                          let box = try? AES.GCM.SealedBox(combined: raw),
                          let plain = try? AES.GCM.open(box, using: k.key),
                          let decoded = try? JSONDecoder().decode(SyncDoc.self, from: plain) else {
                        return .failure(SyncError(message: "Sync-gegevens konden niet worden ontsleuteld. Klopt de sync-code?"))
                    }
                    remote = decoded
                } else if status != 404 {
                    return .failure(SyncError(message: serverMessage(data) ?? "Sync-server gaf foutcode \(status)."))
                }

                // 2. Samenvoegen en lokaal toepassen
                let shadow = loadShadow()
                let joining = shadow == nil && remote != nil
                let merged: SyncDoc = await MainActor.run {
                    var cur = self.exportCurrent()
                    if joining {
                        // Nieuw apparaat: lege standaardprofielen niet meesturen.
                        for (id, d) in cur.data where (d.fav ?? [:]).isEmpty && (d.prog ?? [:]).isEmpty {
                            cur.profiles[id] = nil
                            cur.data[id] = nil
                        }
                    }
                    let now = joining ? 1 : Date().timeIntervalSince1970 * 1000
                    var merged = SyncMerge.mergeDocs(SyncMerge.stampDoc(cur, shadow: shadow, now: now), remote)
                    let remap = SyncMerge.dedupeProfiles(&merged, now: Date().timeIntervalSince1970 * 1000)
                    self.apply(merged, remap: remap)
                    return merged
                }

                // 3. Versleuteld terugschrijven (alleen als er iets veranderd is)
                if let remote, remote == merged {
                    saveShadow(merged)
                    return .success(())
                }
                let plain = try JSONEncoder().encode(merged)
                let sealed = try AES.GCM.seal(plain, using: k.key)
                guard let combined = sealed.combined else { throw SyncError(message: "Versleutelen mislukt.") }
                var put = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
                put.httpMethod = "PUT"
                put.setValue("application/json", forHTTPHeaderField: "Content-Type")
                put.setValue(k.write, forHTTPHeaderField: "X-Write-Key")
                put.httpBody = try JSONSerialization.data(withJSONObject: ["version": version, "data": combined.base64EncodedString()])
                let (putData, putResponse) = try await URLSession.shared.data(for: put)
                let putStatus = (putResponse as? HTTPURLResponse)?.statusCode ?? 0
                if putStatus == 409 { continue }
                guard (200..<300).contains(putStatus) else {
                    return .failure(SyncError(message: serverMessage(putData) ?? "Opslaan op de sync-server mislukt (\(putStatus))."))
                }
                saveShadow(merged)
                return .success(())
            }
            return .failure(SyncError(message: "Te veel gelijktijdige wijzigingen, probeer het zo opnieuw."))
        } catch let e as SyncError {
            return .failure(e)
        } catch {
            return .failure(SyncError(message: "Sync-server niet bereikbaar. Controleer je internetverbinding."))
        }
    }

    private func serverMessage(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
    }

    private func loadShadow() -> SyncDoc? {
        guard let data = try? Data(contentsOf: shadowURL) else { return nil }
        return try? JSONDecoder().decode(SyncDoc.self, from: data)
    }

    private func saveShadow(_ doc: SyncDoc) {
        if let data = try? JSONEncoder().encode(doc) { try? data.write(to: shadowURL, options: .atomic) }
    }

    // MARK: Lokaal ↔ document

    private func exportCurrent() -> SyncDoc {
        var doc = SyncDoc()
        guard let profiles, let userData, let library else { return doc }
        for p in profiles.profiles {
            let id = p.id.uuidString.lowercased()
            doc.profiles[id] = SProfile(name: p.name, emoji: p.emoji, color: p.colorIndex)
            let snap = userData.snapshot(forProfile: p.id.uuidString)
            var fav: [String: SFav] = [:]
            for f in snap.favorites {
                let key = f.hasPrefix("series:") ? "s:" + String(f.dropFirst(7)) : "u:" + f
                fav[key] = SFav(on: true)
            }
            var prog: [String: SProg] = [:]
            for (u, w) in snap.progress {
                prog[u] = SProg(t: Double(w.timeMs) / 1000, d: Double(w.durationMs) / 1000, u: w.updated.timeIntervalSince1970 * 1000)
            }
            var season: [String: SSeason] = [:]
            for (k, v) in snap.seasonPrefs { season[k] = SSeason(a: v.audio.rawValue, s: v.subtitle.rawValue) }
            let set = SSettings(autoNext: snap.autoNext, audio: snap.audio.rawValue, subtitle: snap.subtitle.rawValue,
                                subScale: snap.subScale, subColor: snap.subColor.rawValue, subBg: snap.subBg.rawValue,
                                hideAdult: snap.hideAdult)
            doc.data[id] = SData(fav: fav, prog: prog, season: season, set: set)
        }
        for p in library.playlists {
            if let url = p.sourceURL { doc.playlists[url] = SPlaylist(name: p.name) }
        }
        return doc
    }

    private func apply(_ doc: SyncDoc, remap: [String: String] = [:]) {
        guard let profiles, let userData, let library else { return }
        // Profielen
        var live: [Profile] = []
        for (id, p) in doc.profiles where p.del != true {
            guard let uuid = UUID(uuidString: id) else { continue }
            var prof = Profile(id: uuid, name: p.name, emoji: p.emoji, colorIndex: p.color)
            // Kinderprofiel en pincode zijn lokaal: overnemen van het bestaande profiel.
            if let local = profiles.profiles.first(where: { $0.id == uuid }) {
                prof.kids = local.kids
                prof.pin = local.pin
            }
            live.append(prof)
        }
        guard !live.isEmpty else { return }
        // Behoud de lokale volgorde; nieuwe profielen komen erachter op naam.
        let order = profiles.profiles.map { $0.id }
        live.sort {
            let a = order.firstIndex(of: $0.id) ?? Int.max, b = order.firstIndex(of: $1.id) ?? Int.max
            return a != b ? a < b : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        // Gegevens per profiel
        for p in live {
            guard let d = doc.data[p.id.uuidString.lowercased()] else { continue }
            var snap = userData.snapshot(forProfile: p.id.uuidString)
            snap.favorites = Set((d.fav ?? [:]).filter { $0.value.del != true }.map { item -> String in
                let rest = String(item.key.dropFirst(2))
                return item.key.hasPrefix("s:") ? "series:" + rest : rest
            })
            var progress: [String: WatchProgress] = [:]
            for (u, x) in d.prog ?? [:] {
                progress[u] = WatchProgress(timeMs: Int(x.t * 1000), durationMs: Int(x.d * 1000),
                                            updated: Date(timeIntervalSince1970: x.u / 1000))
            }
            snap.progress = progress
            var prefs: [String: SeasonPreference] = [:]
            for (k, v) in d.season ?? [:] where v.del != true {
                prefs[k] = SeasonPreference(audio: LanguageOption(rawValue: v.a) ?? .automatic,
                                            subtitle: LanguageOption(rawValue: v.s) ?? .automatic)
            }
            snap.seasonPrefs = prefs
            if let s = d.set {
                snap.autoNext = s.autoNext
                snap.audio = LanguageOption(rawValue: s.audio) ?? .automatic
                snap.subtitle = LanguageOption(rawValue: s.subtitle) ?? .automatic
                snap.subScale = s.subScale
                snap.subColor = SubtitleColor(rawValue: s.subColor) ?? .white
                snap.subBg = SubtitleBackground(rawValue: s.subBg) ?? .clear
                snap.hideAdult = s.hideAdult
            }
            userData.restore(snap, forProfile: p.id.uuidString)
        }
        let activeKey = profiles.activeID?.uuidString.lowercased() ?? ""
        let newActive = remap[activeKey].flatMap(UUID.init(uuidString:))
        profiles.replaceAll(live, preferActive: newActive)
        library.setHideAdult(userData.hideAdult)

        // Playlists
        for (url, p) in doc.playlists {
            let existing = library.playlists.first { $0.sourceURL == url }
            if p.del == true, let existing {
                library.delete(existing)
            } else if p.del != true, existing == nil {
                library.addPlaylistSilently(name: p.name, urlString: url)
            }
        }
    }
}
