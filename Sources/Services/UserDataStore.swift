import Foundation
import UIKit

/// Alles wat per profiel verschilt: favorieten, kijkvoortgang, taalvoorkeuren en afspeelinstellingen.
final class UserDataStore: ObservableObject {
    @Published private(set) var profileID = "default"
    @Published private(set) var favorites: Set<String> = []
    @Published private(set) var progress: [String: WatchProgress] = [:]
    @Published private(set) var seasonPrefs: [String: SeasonPreference] = [:]

    @Published var autoNext = true { didSet { save(autoNext, Keys.autoNext) } }
    @Published var defaultAudio: LanguageOption = .automatic { didSet { save(defaultAudio.rawValue, Keys.audio) } }
    @Published var defaultSubtitle: LanguageOption = .automatic { didSet { save(defaultSubtitle.rawValue, Keys.subtitle) } }
    @Published var subtitleScale: Double = 100 { didSet { save(subtitleScale, Keys.subScale) } }
    @Published var subtitleColor: SubtitleColor = .white { didSet { save(subtitleColor.rawValue, Keys.subColor) } }
    @Published var subtitleBackground: SubtitleBackground = .clear { didSet { save(subtitleBackground.rawValue, Keys.subBackground) } }

    @Published var hideAdult = false { didSet { save(hideAdult, Keys.hideAdult) } }

    var subtitleStyle: SubtitleStyle {
        SubtitleStyle(scale: subtitleScale, color: subtitleColor, background: subtitleBackground)
    }

    private enum Keys {
        static let favorites = "favorites"
        static let seasonPrefs = "seasonPrefs"
        static let autoNext = "autoNext"
        static let audio = "defaultAudio"
        static let subtitle = "defaultSubtitle"
        static let subScale = "subtitleScale"
        static let subColor = "subtitleColor"
        static let subBackground = "subtitleBackground"
        static let hideAdult = "hideAdult"
    }

    private let defaults = UserDefaults.standard
    private let support: URL
    private var saveWork: DispatchWorkItem?
    private var isLoading = false

    init() {
        support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }

    // MARK: - Profiel wisselen

    func switchProfile(_ id: String) {
        isLoading = true
        defer { isLoading = false }
        profileID = id
        favorites = Set(defaults.stringArray(forKey: key(Keys.favorites)) ?? [])
        if let data = try? Data(contentsOf: progressURL),
           let p = try? JSONDecoder().decode([String: WatchProgress].self, from: data) {
            progress = p
        } else {
            progress = [:]
        }
        if let data = defaults.data(forKey: key(Keys.seasonPrefs)),
           let p = try? JSONDecoder().decode([String: SeasonPreference].self, from: data) {
            seasonPrefs = p
        } else {
            seasonPrefs = [:]
        }
        autoNext = defaults.object(forKey: key(Keys.autoNext)) as? Bool ?? true
        defaultAudio = LanguageOption(rawValue: defaults.string(forKey: key(Keys.audio)) ?? "") ?? .automatic
        defaultSubtitle = LanguageOption(rawValue: defaults.string(forKey: key(Keys.subtitle)) ?? "") ?? .automatic
        let scale = defaults.double(forKey: key(Keys.subScale))
        subtitleScale = scale > 0 ? scale : 100
        subtitleColor = SubtitleColor(rawValue: defaults.string(forKey: key(Keys.subColor)) ?? "") ?? .white
        subtitleBackground = SubtitleBackground(rawValue: defaults.string(forKey: key(Keys.subBackground)) ?? "") ?? .clear
        hideAdult = defaults.object(forKey: key(Keys.hideAdult)) as? Bool ?? false
    }

    func deleteData(forProfile id: String) {
        for k in [Keys.favorites, Keys.seasonPrefs, Keys.autoNext, Keys.audio, Keys.subtitle, Keys.subScale,
                  Keys.subColor, Keys.subBackground, Keys.hideAdult] {
            defaults.removeObject(forKey: "\(k).\(id)")
        }
        try? FileManager.default.removeItem(at: support.appendingPathComponent("progress.\(id).json"))
    }

    private func key(_ base: String) -> String { "\(base).\(profileID)" }
    private var progressURL: URL { support.appendingPathComponent("progress.\(profileID).json") }

    private func save(_ value: Any, _ base: String) {
        guard !isLoading else { return }
        defaults.set(value, forKey: key(base))
    }

    // MARK: - Cloud sync

    struct Snapshot {
        var favorites: Set<String> = []
        var progress: [String: WatchProgress] = [:]
        var seasonPrefs: [String: SeasonPreference] = [:]
        var autoNext = true
        var audio: LanguageOption = .automatic
        var subtitle: LanguageOption = .automatic
        var subScale: Double = 100
        var subColor: SubtitleColor = .white
        var subBg: SubtitleBackground = .clear
        var hideAdult = false

        /// Vergelijkt inhoudelijk (tijdstempels met een kleine marge door afronding in de sync).
        func sameContent(as o: Snapshot) -> Bool {
            guard favorites == o.favorites, seasonPrefs == o.seasonPrefs, autoNext == o.autoNext, audio == o.audio,
                  subtitle == o.subtitle, subScale == o.subScale, subColor == o.subColor, subBg == o.subBg,
                  hideAdult == o.hideAdult, progress.count == o.progress.count else { return false }
            for (k, a) in progress {
                guard let b = o.progress[k], a.timeMs == b.timeMs, a.durationMs == b.durationMs,
                      abs(a.updated.timeIntervalSince(b.updated)) < 0.01 else { return false }
            }
            return true
        }
    }

    private func matchesActive(_ id: String) -> Bool { id.caseInsensitiveCompare(profileID) == .orderedSame }

    /// Gegevens van een willekeurig profiel (ook niet-actieve) zonder het actieve profiel te wisselen.
    func snapshot(forProfile id: String) -> Snapshot {
        if matchesActive(id) {
            return Snapshot(favorites: favorites, progress: progress, seasonPrefs: seasonPrefs, autoNext: autoNext,
                            audio: defaultAudio, subtitle: defaultSubtitle, subScale: subtitleScale,
                            subColor: subtitleColor, subBg: subtitleBackground, hideAdult: hideAdult)
        }
        func k(_ base: String) -> String { "\(base).\(id)" }
        var s = Snapshot()
        s.favorites = Set(defaults.stringArray(forKey: k(Keys.favorites)) ?? [])
        if let data = try? Data(contentsOf: support.appendingPathComponent("progress.\(id).json")),
           let p = try? JSONDecoder().decode([String: WatchProgress].self, from: data) { s.progress = p }
        if let data = defaults.data(forKey: k(Keys.seasonPrefs)),
           let p = try? JSONDecoder().decode([String: SeasonPreference].self, from: data) { s.seasonPrefs = p }
        s.autoNext = defaults.object(forKey: k(Keys.autoNext)) as? Bool ?? true
        s.audio = LanguageOption(rawValue: defaults.string(forKey: k(Keys.audio)) ?? "") ?? .automatic
        s.subtitle = LanguageOption(rawValue: defaults.string(forKey: k(Keys.subtitle)) ?? "") ?? .automatic
        let scale = defaults.double(forKey: k(Keys.subScale))
        s.subScale = scale > 0 ? scale : 100
        s.subColor = SubtitleColor(rawValue: defaults.string(forKey: k(Keys.subColor)) ?? "") ?? .white
        s.subBg = SubtitleBackground(rawValue: defaults.string(forKey: k(Keys.subBackground)) ?? "") ?? .clear
        s.hideAdult = defaults.object(forKey: k(Keys.hideAdult)) as? Bool ?? false
        return s
    }

    /// Schrijft gesynchroniseerde gegevens weg; is het het actieve profiel, dan wordt de app direct bijgewerkt.
    func restore(_ s: Snapshot, forProfile id: String) {
        // Niets veranderd? Dan ook niets opnieuw tekenen.
        if s.sameContent(as: snapshot(forProfile: id)) { return }
        func k(_ base: String) -> String { "\(base).\(id)" }
        defaults.set(Array(s.favorites), forKey: k(Keys.favorites))
        if let data = try? JSONEncoder().encode(s.seasonPrefs) { defaults.set(data, forKey: k(Keys.seasonPrefs)) }
        defaults.set(s.autoNext, forKey: k(Keys.autoNext))
        defaults.set(s.audio.rawValue, forKey: k(Keys.audio))
        defaults.set(s.subtitle.rawValue, forKey: k(Keys.subtitle))
        defaults.set(s.subScale, forKey: k(Keys.subScale))
        defaults.set(s.subColor.rawValue, forKey: k(Keys.subColor))
        defaults.set(s.subBg.rawValue, forKey: k(Keys.subBackground))
        defaults.set(s.hideAdult, forKey: k(Keys.hideAdult))
        if matchesActive(id) { saveWork?.cancel() }
        if let data = try? JSONEncoder().encode(s.progress) {
            try? data.write(to: support.appendingPathComponent("progress.\(id).json"), options: .atomic)
        }
        if matchesActive(id) { switchProfile(profileID) }
    }

    /// Zorgt dat de laatste kijkvoortgang direct op schijf staat (vóór een sync).
    func flushProgress() {
        guard let work = saveWork, !work.isCancelled else { return }
        work.cancel()
        if let data = try? JSONEncoder().encode(progress) { try? data.write(to: progressURL, options: .atomic) }
    }

    // MARK: - Favorieten

    func isFavorite(_ url: String) -> Bool { favorites.contains(url) }

    func toggleFavorite(_ url: String) {
        if favorites.contains(url) {
            favorites.remove(url)
            Haptics.tap()
        } else {
            favorites.insert(url)
            Haptics.success()
        }
        defaults.set(Array(favorites), forKey: key(Keys.favorites))
    }

    // MARK: - Voortgang

    func progress(for url: String) -> WatchProgress? { progress[url] }

    func setProgress(_ url: String, timeMs: Int, durationMs: Int) {
        progress[url] = WatchProgress(timeMs: timeMs, durationMs: durationMs, updated: Date())
        scheduleProgressSave()
    }

    func markWatched(_ url: String, watched: Bool) {
        Haptics.selection()
        if watched {
            let duration = max(progress[url]?.durationMs ?? 1, 1)
            progress[url] = WatchProgress(timeMs: duration, durationMs: duration, updated: Date())
        } else {
            progress[url] = nil
        }
        scheduleProgressSave()
    }

    /// Haalt titels uit "Verder kijken" (alleen nog niet uitgekeken voortgang).
    func removeFromContinue(_ urls: [String]) {
        Haptics.selection()
        for u in urls where progress[u]?.isWatched == false { progress[u] = nil }
        scheduleProgressSave()
    }

    func clearAllProgress() {
        progress = [:]
        scheduleProgressSave()
    }

    private func scheduleProgressSave() {
        saveWork?.cancel()
        let snapshot = progress
        let url = progressURL
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    // MARK: - Taalvoorkeuren

    private func prefKey(_ seriesKey: String, _ season: Int) -> String { "\(seriesKey)#\(season)" }

    func hasSeasonPreference(seriesKey: String, season: Int) -> Bool {
        seasonPrefs[prefKey(seriesKey, season)] != nil
    }

    func preference(seriesKey: String, season: Int) -> SeasonPreference {
        seasonPrefs[prefKey(seriesKey, season)] ?? SeasonPreference(audio: defaultAudio, subtitle: defaultSubtitle)
    }

    func preference(for entry: MediaEntry) -> SeasonPreference {
        if entry.kind == .episode, let key = entry.seriesKey {
            return preference(seriesKey: key, season: entry.season ?? 1)
        }
        return SeasonPreference(audio: defaultAudio, subtitle: defaultSubtitle)
    }

    func setPreference(_ pref: SeasonPreference, seriesKey: String, seasons: [Int]) {
        for s in seasons { seasonPrefs[prefKey(seriesKey, s)] = pref }
        if let data = try? JSONEncoder().encode(seasonPrefs) { defaults.set(data, forKey: key(Keys.seasonPrefs)) }
    }
}

/// Netflix-achtige profielen.
final class ProfileStore: ObservableObject {
    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var activeID: UUID?
    @Published var showPicker = false
    /// True zolang de keuze bij het opstarten nog moet gebeuren (daarna volgt de intro).
    @Published var launchPick = true
    /// Wordt na de opstartkeuze aangezet om de intro te tonen.
    @Published var playIntro = false
    @Published var showSettings = false

    /// Wordt aangeroepen na het wisselen van profiel (bijv. om 18+-filter toe te passen).
    var onProfileChanged: (() -> Void)?

    private let userData: UserDataStore
    private let defaults = UserDefaults.standard

    static let palette: [(Double, Double, Double, Double, Double, Double)] = [
        (0.0, 0.32, 1.0, 0.25, 0.62, 1.0),
        (1.0, 0.27, 0.36, 1.0, 0.62, 0.2),
        (0.1, 0.8, 0.55, 0.0, 0.6, 0.9),
        (0.95, 0.3, 0.75, 0.55, 0.3, 1.0),
        (1.0, 0.78, 0.15, 1.0, 0.45, 0.1),
        (0.2, 0.45, 1.0, 0.1, 0.85, 0.9),
        (0.55, 0.58, 0.65, 0.25, 0.27, 0.33),
        (0.85, 0.15, 0.2, 0.45, 0.05, 0.15)
    ]

    init(userData: UserDataStore) {
        self.userData = userData
        if let data = defaults.data(forKey: "profiles"),
           let list = try? JSONDecoder().decode([Profile].self, from: data), !list.isEmpty {
            profiles = list
        } else {
            profiles = [Profile(name: "Ik", emoji: "😎", colorIndex: 0)]
            persist()
        }
        let saved = defaults.string(forKey: "activeProfile").flatMap(UUID.init(uuidString:))
        let active = profiles.first { $0.id == saved } ?? profiles[0]
        activeID = active.id
        userData.switchProfile(active.id.uuidString)
        // Altijd eerst kiezen wie er kijkt, net als Netflix.
        showPicker = true
    }

    var active: Profile? { profiles.first { $0.id == activeID } }

    func select(_ profile: Profile) {
        activeID = profile.id
        defaults.set(profile.id.uuidString, forKey: "activeProfile")
        userData.switchProfile(profile.id.uuidString)
        onProfileChanged?()
    }

    func add(name: String, emoji: String, colorIndex: Int) -> Profile {
        let p = Profile(name: name.isEmpty ? "Profiel \(profiles.count + 1)" : name, emoji: emoji, colorIndex: colorIndex)
        profiles.append(p)
        persist()
        return p
    }

    func update(_ profile: Profile) {
        guard let i = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[i] = profile
        persist()
        if profile.id == activeID { onProfileChanged?() }
    }

    func delete(_ profile: Profile) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == profile.id }
        userData.deleteData(forProfile: profile.id.uuidString)
        if activeID == profile.id, let first = profiles.first { select(first) }
        persist()
    }

    /// Vervangt de profielenlijst door de gesynchroniseerde lijst.
    func replaceAll(_ list: [Profile], preferActive: UUID? = nil) {
        guard !list.isEmpty, list != profiles else { return }
        let removed = profiles.filter { p in !list.contains { $0.id == p.id } }
        profiles = list
        removed.forEach { userData.deleteData(forProfile: $0.id.uuidString) }
        persist()
        if let activeID, !list.contains(where: { $0.id == activeID }) {
            // Samengevoegd profiel? Dan direct naar het profiel waarin het is opgegaan.
            if let preferActive, let target = list.first(where: { $0.id == preferActive }) {
                select(target)
            } else if let first = list.first {
                select(first)
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(profiles) { defaults.set(data, forKey: "profiles") }
    }
}
