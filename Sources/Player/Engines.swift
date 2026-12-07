import UIKit
import AVFoundation
import AVKit
import MobileVLCKit

struct PlayerTrack: Identifiable, Hashable {
    let id: String
    let name: String
}

enum EngineState {
    case opening, buffering, playing, paused, ended, error
}

/// Gemeenschappelijke interface voor de Apple-speler (AVPlayer, met beeld-in-beeld)
/// en VLC (speelt vrijwel elk formaat, zoals .ts en .mkv).
protocol PlaybackEngine: AnyObject {
    var view: UIView { get }
    var state: EngineState { get }
    var isPlaying: Bool { get }
    var timeMs: Int { get }
    var durationMs: Int { get }
    var audioTracks: [PlayerTrack] { get }
    var subtitleTracks: [PlayerTrack] { get }
    var currentAudioID: String? { get }
    var currentSubtitleID: String? { get }
    var supportsPiP: Bool { get }
    var isPiPActive: Bool { get }
    var onRestoreFromPiP: (() -> Void)? { get set }

    func load(url: URL, isLocal: Bool)
    func play()
    func pause()
    func stop()
    func seek(toMs: Int)
    func selectAudio(_ id: String)
    func selectSubtitle(_ id: String?)
    func setFill(_ fill: Bool)
    func applySubtitleStyle(_ style: SubtitleStyle)
    func setRate(_ rate: Float)
    func togglePiP()
    func poll()
}

// MARK: - VLC

final class VLCEngine: NSObject, PlaybackEngine {
    let view: UIView
    private let player: VLCMediaPlayer
    private var hasStarted = false
    private(set) var audioTracks: [PlayerTrack] = []
    private(set) var subtitleTracks: [PlayerTrack] = []
    var onRestoreFromPiP: (() -> Void)?

    /// VLC leest de ondertitelstijl alleen bij het aanmaken; een wijziging vraagt een nieuwe engine.
    init(style: SubtitleStyle) {
        let v = UIView()
        v.backgroundColor = .black
        view = v
        var options = [
            "--sub-text-scale=\(Int(style.scale))",
            "--freetype-color=\(style.color.vlcValue)",
            "--freetype-bold"
        ]
        switch style.background {
        case .clear:
            options.append("--freetype-outline-thickness=4")
        case .half, .solid:
            options.append("--freetype-outline-thickness=2")
            options.append("--freetype-background-color=0")
            options.append("--freetype-background-opacity=\(Int(style.background.opacity * 255))")
        }
        player = VLCMediaPlayer(options: options)
        super.init()
        player.drawable = v
    }

    var state: EngineState {
        let s = player.state
        if s == .error { return .error }
        if s == .ended { return .ended }
        if s == .stopped { return hasStarted ? .ended : .opening }
        if s == .paused { return .paused }
        if s == .opening { return .opening }
        return player.isPlaying ? .playing : .buffering
    }

    var isPlaying: Bool { player.isPlaying }

    var timeMs: Int {
        let t: VLCTime? = player.time
        return max(0, Int(t?.intValue ?? 0))
    }

    var durationMs: Int {
        let media: VLCMedia? = player.media
        return max(0, Int(media?.length.intValue ?? 0))
    }

    var currentAudioID: String? {
        let i = player.currentAudioTrackIndex
        return i < 0 ? nil : "\(i)"
    }

    var currentSubtitleID: String? {
        let i = player.currentVideoSubTitleIndex
        return i < 0 ? nil : "\(i)"
    }

    var supportsPiP: Bool { false }
    var isPiPActive: Bool { false }

    func load(url: URL, isLocal: Bool) {
        hasStarted = false
        let media = VLCMedia(url: url)
        media.addOption(isLocal ? ":file-caching=600" : ":network-caching=1500")
        media.addOption(":http-reconnect")
        // Zuinig: hardware-decodering (VideoToolbox) waar mogelijk en geen zware deinterlace-filter.
        media.addOption(":avcodec-hw=any")
        media.addOption(":deinterlace=0")
        player.media = media
        player.play()
    }

    func play() { player.play() }
    func pause() { player.pause() }
    func stop() { player.stop() }

    func seek(toMs: Int) {
        player.time = VLCTime(int: Int32(max(0, toMs)))
    }

    func selectAudio(_ id: String) {
        if let i = Int32(id) { player.currentAudioTrackIndex = i }
    }

    func selectSubtitle(_ id: String?) {
        player.currentVideoSubTitleIndex = id.flatMap { Int32($0) } ?? -1
    }

    func setFill(_ fill: Bool) {
        UIView.animate(withDuration: 0.25) {
            self.view.transform = fill ? CGAffineTransform(scaleX: 1.33, y: 1.33) : .identity
        }
    }

    func applySubtitleStyle(_ style: SubtitleStyle) {}

    func setRate(_ rate: Float) { player.rate = rate }

    func togglePiP() {}

    func poll() {
        if player.isPlaying { hasStarted = true }
        let aNames = (player.audioTrackNames as? [Any] ?? []).map { "\($0)" }
        let aIdx = (player.audioTrackIndexes as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.int32Value }
        let audio = zip(aIdx, aNames).filter { $0.0 >= 0 }.map { PlayerTrack(id: "\($0.0)", name: $0.1) }
        if audio != audioTracks { audioTracks = audio }

        let sNames = (player.videoSubTitlesNames as? [Any] ?? []).map { "\($0)" }
        let sIdx = (player.videoSubTitlesIndexes as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.int32Value }
        let subs = zip(sIdx, sNames).filter { $0.0 >= 0 }.map { PlayerTrack(id: "\($0.0)", name: $0.1) }
        if subs != subtitleTracks { subtitleTracks = subs }
    }
}

// MARK: - AVPlayer

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

final class AVEngine: NSObject, PlaybackEngine, AVPictureInPictureControllerDelegate {
    private let layerView = PlayerLayerView()
    private let player = AVPlayer()
    private var pip: AVPictureInPictureController?
    private var endObserver: NSObjectProtocol?
    private var ended = false
    private var audibleGroup: AVMediaSelectionGroup?
    private var legibleGroup: AVMediaSelectionGroup?
    private var style = SubtitleStyle(scale: 100, color: .white, background: .clear)
    private(set) var audioTracks: [PlayerTrack] = []
    private(set) var subtitleTracks: [PlayerTrack] = []
    var onRestoreFromPiP: (() -> Void)?

    var view: UIView { layerView }

    override init() {
        super.init()
        layerView.backgroundColor = .black
        layerView.playerLayer.player = player
        layerView.playerLayer.videoGravity = .resizeAspect
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        if AVPictureInPictureController.isPictureInPictureSupported(),
           let controller = AVPictureInPictureController(playerLayer: layerView.playerLayer) {
            controller.canStartPictureInPictureAutomaticallyFromInline = true
            controller.delegate = self
            pip = controller
        }
    }

    deinit {
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
    }

    var state: EngineState {
        guard let item = player.currentItem else { return .opening }
        if item.status == .failed || item.error != nil { return .error }
        if ended { return .ended }
        if item.status == .unknown { return .opening }
        switch player.timeControlStatus {
        case .playing: return .playing
        case .paused: return .paused
        case .waitingToPlayAtSpecifiedRate: return .buffering
        @unknown default: return .buffering
        }
    }

    var isPlaying: Bool { player.timeControlStatus == .playing }

    var timeMs: Int {
        let s = player.currentTime().seconds
        return s.isFinite ? max(0, Int(s * 1000)) : 0
    }

    var durationMs: Int {
        guard let d = player.currentItem?.duration.seconds, d.isFinite else { return 0 }
        return max(0, Int(d * 1000))
    }

    var currentAudioID: String? { selectedIndex(in: audibleGroup) }
    var currentSubtitleID: String? { selectedIndex(in: legibleGroup) }

    var supportsPiP: Bool { pip != nil }
    var isPiPActive: Bool { pip?.isPictureInPictureActive ?? false }

    func load(url: URL, isLocal: Bool) {
        ended = false
        audibleGroup = nil
        legibleGroup = nil
        audioTracks = []
        subtitleTracks = []

        let options: [String: Any] = isLocal ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": LibraryStore.userAgent]]
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = isLocal ? 0 : 10
        item.textStyleRules = Self.rules(for: style)

        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.ended = true
        }
        player.replaceCurrentItem(with: item)
        player.play()

        Task { [weak self] in
            let audible = try? await asset.loadMediaSelectionGroup(for: .audible)
            let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
            await MainActor.run {
                guard let self else { return }
                self.audibleGroup = audible
                self.legibleGroup = legible
                self.audioTracks = Self.tracks(in: audible)
                self.subtitleTracks = Self.tracks(in: legible)
            }
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let o = endObserver {
            NotificationCenter.default.removeObserver(o)
            endObserver = nil
        }
    }

    func seek(toMs: Int) {
        ended = false
        player.seek(to: CMTime(value: CMTimeValue(max(0, toMs)), timescale: 1000))
    }

    func selectAudio(_ id: String) {
        guard let group = audibleGroup, let i = Int(id), i < group.options.count else { return }
        player.currentItem?.select(group.options[i], in: group)
    }

    func selectSubtitle(_ id: String?) {
        guard let group = legibleGroup else { return }
        if let id, let i = Int(id), i < group.options.count {
            player.currentItem?.select(group.options[i], in: group)
        } else {
            player.currentItem?.select(nil, in: group)
        }
    }

    func setFill(_ fill: Bool) {
        layerView.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    func setRate(_ rate: Float) {
        player.defaultRate = rate
        if player.timeControlStatus == .playing { player.rate = rate }
    }

    func applySubtitleStyle(_ newStyle: SubtitleStyle) {
        style = newStyle
        player.currentItem?.textStyleRules = Self.rules(for: newStyle)
    }

    private static func rules(for style: SubtitleStyle) -> [AVTextStyleRule] {
        let (r, g, b) = style.color.rgb
        var attributes: [String: Any] = [
            kCMTextMarkupAttribute_RelativeFontSize as String: style.scale,
            kCMTextMarkupAttribute_ForegroundColorARGB as String: [1.0, r, g, b],
            kCMTextMarkupAttribute_BoldStyle as String: true
        ]
        if style.background.opacity > 0 {
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [style.background.opacity, 0.0, 0.0, 0.0]
        }
        guard let rule = AVTextStyleRule(textMarkupAttributes: attributes) else { return [] }
        return [rule]
    }

    func togglePiP() {
        guard let pip else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
    }

    func poll() {}

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        onRestoreFromPiP?()
        completionHandler(true)
    }

    private func selectedIndex(in group: AVMediaSelectionGroup?) -> String? {
        guard let group, let item = player.currentItem,
              let selected = item.currentMediaSelection.selectedMediaOption(in: group),
              let index = group.options.firstIndex(of: selected) else { return nil }
        return "\(index)"
    }

    private static func tracks(in group: AVMediaSelectionGroup?) -> [PlayerTrack] {
        guard let group else { return [] }
        return group.options.enumerated().map { index, option in
            var name = option.displayName
            if let code = option.extendedLanguageTag ?? option.locale?.identifier,
               !name.lowercased().contains(code.lowercased()) {
                name += " [\(code)]"
            }
            return PlayerTrack(id: "\(index)", name: name)
        }
    }
}
