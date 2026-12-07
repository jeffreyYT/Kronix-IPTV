import Foundation
import UIKit
import MediaPlayer
import AVFoundation

final class PlayerController: ObservableObject {
    @Published private(set) var entry: MediaEntry
    @Published private(set) var engine: PlaybackEngine
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = true
    @Published private(set) var timeMs = 0
    @Published private(set) var durationMs = 0
    @Published private(set) var audioTracks: [PlayerTrack] = []
    @Published private(set) var subtitleTracks: [PlayerTrack] = []
    @Published private(set) var currentAudio: String?
    @Published private(set) var currentSubtitle: String?
    @Published private(set) var countdown: Int?
    @Published private(set) var errorText: String?
    @Published private(set) var finished = false
    @Published private(set) var isOffline = false
    @Published private(set) var isPiPActive = false
    @Published private(set) var rate: Float = 1
    @Published private(set) var sleepEndsAt: Date?
    @Published private(set) var sleepAtEpisodeEnd = false
    @Published var isFill = false {
        didSet { engine.setFill(isFill) }
    }

    var onRestoreFromPiP: (() -> Void)? {
        didSet { engine.onRestoreFromPiP = onRestoreFromPiP }
    }

    private let library: LibraryStore
    private let userData: UserDataStore
    private let downloads: DownloadManager

    private var timer: Timer?
    private var countdownTimer: Timer?
    private var openedAt = Date()
    private var playingSince: Date?
    private var hasPlayed = false
    private var didResume = false
    private var audioDone = false
    private var subtitleDone = false
    private var userChoseAudio = false
    private var userChoseSubtitle = false
    private var lastSave = Date.distantPast
    private var lastNowPlaying = Date.distantPast
    private var endHandled = false
    private var usedFallback = false
    private var remoteTargets: [Any] = []
    private var appliedStyle: SubtitleStyle?
    private var pendingSeekMs: Int?
    private var pendingAudio: String?
    private var pendingSubtitle: String??
    private var backgroundObserver: NSObjectProtocol?

    init(entry: MediaEntry, library: LibraryStore, userData: UserDataStore, downloads: DownloadManager) {
        self.entry = entry
        self.library = library
        self.userData = userData
        self.downloads = downloads
        self.engine = AVEngine()
        // Zuinig: de app naar de achtergrond (zonder beeld-in-beeld) pauzeert de video, zoals Netflix.
        // Anders blijft de telefoon op de achtergrond beeld decoderen en wordt hij warm.
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, !self.engine.isPiPActive, self.engine.isPlaying else { return }
            self.engine.pause()
            self.isPlaying = false
            self.saveProgress()
        }
    }

    deinit {
        timer?.invalidate()
        countdownTimer?.invalidate()
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
    }

    // MARK: - Afgeleide waarden

    var isLive: Bool { entry.kind == .live }
    var nextEpisode: MediaEntry? { library.nextEpisode(after: entry) }
    var remainingMs: Int { max(0, durationMs - timeMs) }
    var position: Double { durationMs > 0 ? min(1, Double(timeMs) / Double(durationMs)) : 0 }
    var supportsPiP: Bool { engine.supportsPiP }
    var currentSeason: Int? { entry.kind == .episode ? (entry.season ?? 1) : nil }

    var showNextPill: Bool {
        entry.kind == .episode && countdown == nil && durationMs > 0 && remainingMs < 60_000 && remainingMs > 0 && nextEpisode != nil
    }

    // MARK: - Besturing

    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        setupRemoteCommands()
        load(entry)
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        saveProgress()
        SyncManager.shared.syncSoon(delay: 2)
        timer?.invalidate()
        timer = nil
        cancelCountdown()
        engine.stop()
        teardownRemoteCommands()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func load(_ newEntry: MediaEntry) {
        saveProgress()
        cancelCountdown()
        engine.stop()

        entry = newEntry
        finished = false
        errorText = nil
        hasPlayed = false
        didResume = false
        audioDone = false
        subtitleDone = false
        userChoseAudio = false
        userChoseSubtitle = false
        endHandled = false
        usedFallback = false
        pendingSeekMs = nil
        pendingAudio = nil
        pendingSubtitle = nil
        playingSince = nil
        audioTracks = []
        subtitleTracks = []
        timeMs = 0
        durationMs = 0
        isBuffering = true
        openedAt = Date()

        let local = downloads.localURL(for: newEntry)
        isOffline = local != nil
        guard let url = local ?? URL(string: newEntry.url) else {
            errorText = "Deze stream-URL is ongeldig."
            return
        }
        let (newEngine, playURL) = makeEngine(for: url, isLocal: local != nil)
        install(newEngine)
        newEngine.load(url: playURL, isLocal: local != nil)
        updateNowPlaying()
    }

    func retry() { load(entry) }

    func togglePlay() {
        if engine.isPlaying { engine.pause() } else { engine.play() }
        isPlaying.toggle()
        updateNowPlaying()
    }

    func skip(seconds: Int) {
        guard durationMs > 0 else { return }
        Haptics.tap()
        let target = max(0, min(durationMs - 1_000, timeMs + seconds * 1_000))
        engine.seek(toMs: target)
        timeMs = target
    }

    func seek(to fraction: Double) {
        guard durationMs > 0 else { return }
        let target = Int(Double(durationMs) * max(0, min(0.999, fraction)))
        engine.seek(toMs: target)
        timeMs = target
    }

    func selectAudio(_ id: String) {
        Haptics.selection()
        userChoseAudio = true
        engine.selectAudio(id)
        currentAudio = id
    }

    func selectSubtitle(_ id: String?) {
        Haptics.selection()
        userChoseSubtitle = true
        engine.selectSubtitle(id)
        currentSubtitle = id
    }

    func togglePiP() {
        Haptics.rigid()
        engine.togglePiP()
    }

    // MARK: - Snelheid & slaaptimer

    func setRate(_ newRate: Float) {
        Haptics.selection()
        rate = newRate
        engine.setRate(newRate)
    }

    /// Slaaptimer in minuten; nil zet hem uit.
    func setSleepTimer(minutes: Int?) {
        if minutes != nil { Haptics.success() } else { Haptics.tap() }
        sleepAtEpisodeEnd = false
        sleepEndsAt = minutes.map { Date().addingTimeInterval(TimeInterval($0 * 60)) }
    }

    func setSleepAtEpisodeEnd() {
        Haptics.success()
        sleepEndsAt = nil
        sleepAtEpisodeEnd = true
    }

    var sleepLabel: String? {
        if sleepAtEpisodeEnd { return "Einde aflevering" }
        guard let end = sleepEndsAt else { return nil }
        let minutes = max(1, Int(ceil(end.timeIntervalSinceNow / 60)))
        return "\(minutes) min"
    }

    func playNext() {
        guard let next = nextEpisode else { return }
        Haptics.press()
        markWatched()
        load(next)
    }

    func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdown = nil
    }

    @discardableResult
    func rememberForSeason(allSeasons: Bool) -> String? {
        guard entry.kind == .episode, let key = entry.seriesKey, let season = currentSeason else { return nil }
        let audioName = audioTracks.first { $0.id == currentAudio }?.name ?? ""
        let audio = LanguageOption.detect(audioName) ?? .automatic
        let subtitle: LanguageOption
        if let cs = currentSubtitle {
            subtitle = LanguageOption.detect(subtitleTracks.first { $0.id == cs }?.name ?? "") ?? .automatic
        } else {
            subtitle = .off
        }
        let seasons = allSeasons ? (library.library.seriesByKey[key]?.seasonNumbers ?? [season]) : [season]
        userData.setPreference(SeasonPreference(audio: audio, subtitle: subtitle), seriesKey: key, seasons: seasons)
        return "Audio: \(audio.label) · Ondertiteling: \(subtitle.label)"
    }

    // MARK: - Engine-keuze

    /// Apple-speler waar het kan (beeld-in-beeld, AirPlay, zuinig); VLC voor .ts/.mkv en als vangnet.
    private func makeEngine(for url: URL, isLocal: Bool) -> (PlaybackEngine, URL) {
        let ext = url.pathExtension.lowercased()
        if ["m3u8", "mp4", "m4v", "mov"].contains(ext) {
            return (AVEngine(), url)
        }
        // Xtream-live: dezelfde zender is meestal ook als HLS (.m3u8) beschikbaar.
        let s = url.absoluteString
        if !isLocal, entry.kind == .live, s.contains("/live/"), s.lowercased().hasSuffix(".ts"),
           let hls = URL(string: String(s.dropLast(3)) + ".m3u8") {
            return (AVEngine(), hls)
        }
        return (VLCEngine(style: userData.subtitleStyle), url)
    }

    private func install(_ newEngine: PlaybackEngine) {
        newEngine.onRestoreFromPiP = onRestoreFromPiP
        newEngine.setFill(isFill)
        if rate != 1 { newEngine.setRate(rate) }
        let style = userData.subtitleStyle
        newEngine.applySubtitleStyle(style)
        appliedStyle = style
        engine = newEngine
    }

    // MARK: - Ondertitelstijl

    /// Direct zichtbaar maken (Apple-speler past het live toe).
    func previewSubtitleStyle() {
        guard engine is AVEngine else { return }
        let style = userData.subtitleStyle
        engine.applySubtitleStyle(style)
        appliedStyle = style
    }

    /// Bij VLC moet de stream opnieuw geopend worden; positie en sporen blijven behouden.
    func commitSubtitleStyle() {
        let style = userData.subtitleStyle
        guard style != appliedStyle else { return }
        guard engine is VLCEngine else {
            previewSubtitleStyle()
            return
        }
        let local = downloads.localURL(for: entry)
        guard let url = local ?? URL(string: entry.url) else { return }
        let keepTime = timeMs
        let keepAudio = currentAudio
        let keepSubtitle = currentSubtitle
        engine.stop()
        let vlc = VLCEngine(style: style)
        install(vlc)
        vlc.load(url: url, isLocal: local != nil)
        hasPlayed = false
        playingSince = nil
        openedAt = Date()
        didResume = true
        userChoseAudio = true
        userChoseSubtitle = true
        usedFallback = true
        isBuffering = true
        pendingSeekMs = isLive ? nil : keepTime
        pendingAudio = keepAudio
        pendingSubtitle = .some(keepSubtitle)
    }

    private func applyPending() {
        guard hasPlayed else { return }
        if let ms = pendingSeekMs, durationMs > 0 {
            engine.seek(toMs: ms)
            pendingSeekMs = nil
        }
        if let a = pendingAudio, audioTracks.contains(where: { $0.id == a }) {
            engine.selectAudio(a)
            pendingAudio = nil
        }
        if let wanted = pendingSubtitle {
            if let id = wanted {
                if subtitleTracks.contains(where: { $0.id == id }) {
                    engine.selectSubtitle(id)
                    pendingSubtitle = nil
                }
            } else {
                engine.selectSubtitle(nil)
                pendingSubtitle = nil
            }
        }
    }

    /// Valt terug op VLC als de Apple-speler de stream niet trekt.
    private func fallbackToVLC() -> Bool {
        guard !usedFallback, engine is AVEngine else { return false }
        usedFallback = true
        engine.stop()
        let local = downloads.localURL(for: entry)
        guard let url = local ?? URL(string: entry.url) else { return false }
        let vlc = VLCEngine(style: userData.subtitleStyle)
        install(vlc)
        vlc.load(url: url, isLocal: local != nil)
        openedAt = Date()
        errorText = nil
        return true
    }

    // MARK: - Tick

    private func tick() {
        engine.poll()
        let state = engine.state
        let playing = engine.isPlaying
        if playing != isPlaying { isPlaying = playing }

        let d = engine.durationMs
        if d != durationMs { durationMs = d }
        let t = engine.timeMs
        if t != timeMs { timeMs = t }

        if playing && !hasPlayed {
            hasPlayed = true
            playingSince = Date()
            updateNowPlaying()
        }

        let buffering = state == .opening || state == .buffering
        if buffering != isBuffering { isBuffering = buffering }

        let pipActive = engine.isPiPActive
        if pipActive != isPiPActive { isPiPActive = pipActive }

        if state == .error {
            if !fallbackToVLC() && errorText == nil {
                errorText = "Deze stream kan niet worden afgespeeld."
                Haptics.error()
            }
            return
        }
        let timeout: TimeInterval = engine is AVEngine ? 12 : 30
        if !hasPlayed && Date().timeIntervalSince(openedAt) > timeout && errorText == nil {
            if !fallbackToVLC() {
                errorText = "De stream reageert niet. Controleer je verbinding of probeer het opnieuw."
                Haptics.error()
            }
            return
        }

        readTracks()
        applyPending()
        applyPreferences()
        resumeIfNeeded()

        if hasPlayed && state == .ended && !endHandled {
            endHandled = true
            handleEnded()
        }

        if let end = sleepEndsAt, Date() >= end {
            sleepEndsAt = nil
            engine.pause()
            updateNowPlaying()
        }

        if playing && Date().timeIntervalSince(lastSave) > 5 { saveProgress() }
        if Date().timeIntervalSince(lastNowPlaying) > 5 { updateNowPlaying() }
    }

    private func readTracks() {
        let a = engine.audioTracks
        if a != audioTracks { audioTracks = a }
        let s = engine.subtitleTracks
        if s != subtitleTracks { subtitleTracks = s }
        let ca = engine.currentAudioID
        if ca != currentAudio { currentAudio = ca }
        let cs = engine.currentSubtitleID
        if cs != currentSubtitle { currentSubtitle = cs }
    }

    private func applyPreferences() {
        guard hasPlayed, let since = playingSince else { return }
        let elapsed = Date().timeIntervalSince(since)
        let pref = userData.preference(for: entry)

        if !audioDone && !userChoseAudio {
            if !pref.audio.isLanguage {
                audioDone = true
            } else if let match = audioTracks.first(where: { pref.audio.matches($0.name) }) {
                if currentAudio != match.id { engine.selectAudio(match.id) }
                if elapsed > 4 { audioDone = true }
            } else if elapsed > 15 {
                audioDone = true
            }
        }

        if !subtitleDone && !userChoseSubtitle {
            switch pref.subtitle {
            case .automatic:
                subtitleDone = true
            case .off:
                if currentSubtitle != nil { engine.selectSubtitle(nil) }
                if elapsed > 10 { subtitleDone = true }
            default:
                let matches = subtitleTracks.filter { pref.subtitle.matches($0.name) }
                let best = matches.first { !$0.name.lowercased().contains("forced") } ?? matches.first
                if let best {
                    if currentSubtitle != best.id { engine.selectSubtitle(best.id) }
                    if elapsed > 10 { subtitleDone = true }
                } else if elapsed > 15 {
                    if currentSubtitle != nil { engine.selectSubtitle(nil) }
                    subtitleDone = true
                } else if currentSubtitle != nil {
                    engine.selectSubtitle(nil)
                }
            }
        }
    }

    private func resumeIfNeeded() {
        guard !didResume, hasPlayed, !isLive, durationMs > 0 else { return }
        didResume = true
        guard let saved = userData.progress(for: entry.url), !saved.isWatched else { return }
        if saved.timeMs > 30_000 && saved.timeMs < durationMs - 60_000 {
            engine.seek(toMs: saved.timeMs)
        }
    }

    private func handleEnded() {
        if isLive {
            load(entry)
            return
        }
        markWatched()
        if sleepAtEpisodeEnd {
            sleepAtEpisodeEnd = false
            engine.pause()
            return
        }
        if entry.kind == .episode, userData.autoNext, nextEpisode != nil {
            Haptics.gentle()
            countdown = 5
            countdownTimer?.invalidate()
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                guard let self, let c = self.countdown else { return }
                if c <= 1 { self.playNext() } else { self.countdown = c - 1 }
            }
            RunLoop.main.add(t, forMode: .common)
            countdownTimer = t
        } else {
            finished = true
        }
    }

    private func markWatched() {
        guard !isLive, durationMs > 0 else { return }
        userData.setProgress(entry.url, timeMs: durationMs, durationMs: durationMs)
    }

    private func saveProgress() {
        lastSave = Date()
        guard !isLive, hasPlayed, !endHandled, durationMs > 60_000, timeMs > 5_000 else { return }
        userData.setProgress(entry.url, timeMs: timeMs, durationMs: durationMs)
    }

    // MARK: - Vergrendelscherm & bediening op afstand

    private func updateNowPlaying() {
        lastNowPlaying = Date()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: entry.playerTitle,
            MPNowPlayingInfoPropertyIsLiveStream: isLive,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let sub = entry.playerSubtitle { info[MPMediaItemPropertyArtist] = sub }
        if !isLive && durationMs > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = Double(durationMs) / 1000
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(timeMs) / 1000
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemoteCommands() {
        teardownRemoteCommands()
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        remoteTargets = [
            center.playCommand.addTarget { [weak self] _ in
                self?.engine.play()
                self?.updateNowPlaying()
                return .success
            },
            center.pauseCommand.addTarget { [weak self] _ in
                self?.engine.pause()
                self?.updateNowPlaying()
                return .success
            },
            center.togglePlayPauseCommand.addTarget { [weak self] _ in
                self?.togglePlay()
                return .success
            },
            center.skipForwardCommand.addTarget { [weak self] _ in
                self?.skip(seconds: 10)
                return .success
            },
            center.skipBackwardCommand.addTarget { [weak self] _ in
                self?.skip(seconds: -10)
                return .success
            },
            center.nextTrackCommand.addTarget { [weak self] _ in
                guard let self, self.nextEpisode != nil else { return .noSuchContent }
                self.playNext()
                return .success
            }
        ]
    }

    private func teardownRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        let commands: [MPRemoteCommand] = [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                                           center.skipForwardCommand, center.skipBackwardCommand, center.nextTrackCommand]
        for target in remoteTargets {
            for command in commands { command.removeTarget(target) }
        }
        remoteTargets = []
    }
}
