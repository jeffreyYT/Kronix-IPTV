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
        showPicker = profiles.count > 1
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
    }

    func delete(_ profile: Profile) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == profile.id }
        userData.deleteData(forProfile: profile.id.uuidString)
        if activeID == profile.id, let first = profiles.first { select(first) }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(profiles) { defaults.set(data, forKey: "profiles") }
    }
}
