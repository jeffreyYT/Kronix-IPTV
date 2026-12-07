import SwiftUI
import UIKit

/// Beheert de ene speler in de app: volledig scherm of geminimaliseerd onderin.
@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published private(set) var controller: PlayerController?
    @Published private(set) var isExpanded = false

    private var library: LibraryStore?
    private var userData: UserDataStore?
    private var downloads: DownloadManager?

    func configure(library: LibraryStore, userData: UserDataStore, downloads: DownloadManager) {
        self.library = library
        self.userData = userData
        self.downloads = downloads
    }

    func play(_ entry: MediaEntry) {
        if let c = controller {
            c.load(entry)
        } else {
            guard let library, let userData, let downloads else { return }
            let c = PlayerController(entry: entry, library: library, userData: userData, downloads: downloads)
            c.onRestoreFromPiP = { [weak self] in
                Task { @MainActor in self?.expand() }
            }
            controller = c
            c.start()
        }
        expand()
    }

    func expand() {
        Haptics.gentle()
        withAnimation(kronixSpring) { isExpanded = true }
        OrientationLock.set(.landscape)
    }

    func minimize() {
        Haptics.gentle()
        withAnimation(kronixSpring) { isExpanded = false }
        OrientationLock.set(OrientationLock.appDefault)
    }

    func close() {
        Haptics.tap()
        controller?.stop()
        withAnimation(.easeInOut(duration: 0.25)) {
            controller = nil
            isExpanded = false
        }
        OrientationLock.set(OrientationLock.appDefault)
    }
}

enum OrientationLock {
    static var current: UIInterfaceOrientationMask = .portrait

    static func set(_ mask: UIInterfaceOrientationMask) {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let target: UIInterfaceOrientationMask = isPad ? .all : mask
        current = target
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in }
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }

    static var appDefault: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    }

    static var safeInsets: UIEdgeInsets {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } }
            .first
        return window?.safeAreaInsets ?? .zero
    }
}

struct VideoSurface: UIViewRepresentable {
    let engine: PlaybackEngine

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        container.clipsToBounds = true
        attach(engine.view, to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if engine.view.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            attach(engine.view, to: container)
        }
    }

    private func attach(_ view: UIView, to container: UIView) {
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
    }
}

struct PlayerOverlay: View {
    @EnvironmentObject private var playback: PlaybackCoordinator

    var body: some View {
        if let controller = playback.controller {
            PlayerHost(vm: controller, expanded: playback.isExpanded)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

enum PlayerSheet: String, Identifiable {
    case tracks, options, episodes
    var id: String { rawValue }
}

struct PlayerHost: View {
    @ObservedObject var vm: PlayerController
    let expanded: Bool
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var xt = XtreamService.shared

    private var isCatchUp: Bool { vm.entry.group.hasPrefix("Terugkijken") }

    /// Live tv: naar de vorige/volgende zender in dezelfde categorie.
    private func zap(_ dir: Int) {
        let e = vm.entry
        let lib = library.library
        var list = lib.liveByGroup[e.group] ?? []
        if !list.contains(where: { $0.url == e.url }) { list = lib.live }
        guard list.count > 1 else { return }
        let i = list.firstIndex(where: { $0.url == e.url }) ?? 0
        let next = list[(i + dir + list.count) % list.count]
        Haptics.tap()
        LocalPrefs.shared.pushRecent(next.url)
        playback.play(next)
    }

    @State private var showControls = true
    @State private var activeSheet: PlayerSheet?
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var hideToken = 0
    @State private var dragY: CGFloat = 0

    private let miniHeight: CGFloat = 68
    private let miniVideoWidth: CGFloat = 108

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let insets = OrientationLock.safeInsets
            let barCenterY = size.height - insets.bottom - 49 - 10 - miniHeight / 2
            let videoW = expanded ? size.width : miniVideoWidth
            let videoH = expanded ? size.height : miniHeight - 10
            let videoX = expanded ? size.width / 2 : 12 + 5 + miniVideoWidth / 2
            let videoY = expanded ? size.height / 2 + dragY : barCenterY
            let dragScale = expanded ? max(0.75, 1 - dragY / 900) : 1

            ZStack(alignment: .topLeading) {
                if expanded {
                    Color.black
                        .opacity(1 - Double(min(dragY, 300)) / 450)
                        .transition(.opacity)
                }

                if !expanded {
                    miniBar(width: size.width - 24)
                        .position(x: size.width / 2, y: barCenterY)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                VideoSurface(engine: vm.engine)
                    .frame(width: videoW, height: videoH)
                    .clipShape(RoundedRectangle(cornerRadius: expanded ? (dragY > 0 ? 18 : 0) : 10, style: .continuous))
                    .scaleEffect(dragScale)
                    .position(x: videoX, y: videoY)
                    .allowsHitTesting(false)

                if expanded {
                    expandedLayer(size: size)
                        .offset(y: dragY)
                        .opacity(dragY > 10 ? 0 : 1)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        .statusBarHidden(expanded)
        .persistentSystemOverlays(expanded ? .hidden : .automatic)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            scheduleHide()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: vm.finished) { done in
            if done { playback.close() }
        }
        .onChange(of: expanded) { isExpanded in
            if isExpanded {
                showControls = true
                scheduleHide()
            }
        }
        .sheet(item: $activeSheet, onDismiss: { scheduleHide() }) { sheet in
            switch sheet {
            case .tracks: TrackSelectionSheet(vm: vm)
            case .options: PlaybackOptionsSheet(vm: vm)
            case .episodes: PlayerEpisodesSheet(current: vm.entry)
            }
        }
    }

    // MARK: - Mini-player

    private func miniBar(width: CGFloat) -> some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: miniVideoWidth, height: miniHeight - 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.entry.playerTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(vm.entry.playerSubtitle ?? (vm.isLive ? "Live" : vm.entry.group))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                vm.togglePlay()
            } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                playback.close()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 36, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 5)
        .frame(width: width, height: miniHeight)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottom) {
            if !vm.isLive && vm.durationMs > 0 {
                ProgressLine(value: vm.position)
                    .frame(height: 2)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 1)
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
        .contentShape(Rectangle())
        .onTapGesture { playback.expand() }
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                if value.translation.height < -30 { playback.expand() }
                if value.translation.height > 40 { playback.close() }
            }
        )
    }

    // MARK: - Volledig scherm

    private func expandedLayer(size: CGSize) -> some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { vm.isFill.toggle() }
                .onTapGesture { toggleControls() }
                .gesture(
                    DragGesture(minimumDistance: 15)
                        .onChanged { value in
                            let wasPast = dragY > 120
                            if value.translation.height > 0 { dragY = value.translation.height }
                            if (dragY > 120) != wasPast { Haptics.selection() }
                        }
                        .onEnded { value in
                            if value.translation.height > 120 {
                                playback.minimize()
                                dragY = 0
                            } else {
                                withAnimation(kronixSpring) { dragY = 0 }
                            }
                        }
                )

            if vm.isBuffering && vm.errorText == nil {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.6)
                    .allowsHitTesting(false)
            }

            if showControls && vm.errorText == nil {
                controls.transition(.opacity)
            }

            if vm.showNextPill && !showControls {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        nextPillButton
                    }
                }
                .padding(28)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if let c = vm.countdown, let next = vm.nextEpisode {
                countdownOverlay(seconds: c, next: next)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if let err = vm.errorText {
                errorOverlay(err)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(.easeInOut(duration: 0.25), value: vm.showNextPill)
        .animation(.easeInOut(duration: 0.25), value: vm.countdown)
    }

    private var controls: some View {
        let insets = OrientationLock.safeInsets
        return ZStack {
            LinearGradient(colors: [.black.opacity(0.75), .clear, .clear, .black.opacity(0.85)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                centerButtons
                Spacer()
                if !vm.isLive { bottomBar }
            }
            .padding(.leading, max(24, insets.left))
            .padding(.trailing, max(24, insets.right))
            .padding(.top, max(14, insets.top))
            .padding(.bottom, max(14, insets.bottom))
        }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            roundButton("chevron.down") { playback.minimize() }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    if vm.isLive {
                        Text("LIVE")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 4))
                    }
                    if vm.isOffline {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent2)
                    }
                    Text(vm.entry.playerTitle)
                        .font(.headline)
                        .lineLimit(1)
                        .onAppear { if vm.isLive { xt.request(vm.entry.url) } }
                        .onChange(of: vm.entry.url) { u in if vm.isLive { xt.request(u) } }
                }
                if vm.isLive, !isCatchUp, let n = xt.nowPlaying(vm.entry.url) {
                    Text("Nu: \(n.now.title) · tot \(XtreamService.time(n.now.end))" + (n.next.map { " · daarna \($0.title)" } ?? ""))
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                } else if let sub = vm.entry.playerSubtitle {
                    Text(sub)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)

            Spacer()

            if vm.nextEpisode != nil {
                Button {
                    vm.playNext()
                    scheduleHide()
                } label: {
                    Label("Volgende", systemImage: "forward.end.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .foregroundStyle(.white)
            }

            Button {
                Haptics.tap()
                hideToken += 1
                activeSheet = .options
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: vm.sleepLabel != nil ? "moon.zzz.fill" : "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                    if let label = vm.sleepLabel {
                        Text(label).font(.caption.weight(.semibold))
                    } else if vm.rate != 1 {
                        Text(PlaybackOptionsSheet.rateLabel(vm.rate)).font(.caption.weight(.semibold))
                    }
                }
                .foregroundStyle(.white)
                .frame(minWidth: 41, minHeight: 41)
                .padding(.horizontal, (vm.sleepLabel != nil || vm.rate != 1) ? 10 : 0)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(PressableStyle())

            if vm.supportsPiP {
                roundButton(vm.isPiPActive ? "pip.exit" : "pip.enter") {
                    vm.togglePiP()
                    scheduleHide()
                }
            }
            roundButton(vm.isFill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                vm.isFill.toggle()
                scheduleHide()
            }
            if vm.entry.kind == .episode {
                roundButton("rectangle.stack.fill") {
                    Haptics.tap()
                    activeSheet = .episodes
                    hideToken += 1
                }
            }
            roundButton("captions.bubble.fill") {
                Haptics.tap()
                activeSheet = .tracks
                hideToken += 1
            }
            roundButton("xmark") { playback.close() }
        }
    }

    private var centerButtons: some View {
        HStack(spacing: 56) {
            if !vm.isLive {
                roundButton("gobackward.10", size: 26) {
                    vm.skip(seconds: -10)
                    scheduleHide()
                }
            } else if !isCatchUp {
                roundButton("chevron.up", size: 26) {
                    zap(-1)
                    scheduleHide()
                }
                .accessibilityLabel("Vorige zender")
            }
            Button {
                Haptics.tap()
                vm.togglePlay()
                scheduleHide()
            } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 78, height: 78)
                    .background(Theme.gradient, in: Circle())
                    .shadow(color: Theme.accent.opacity(0.5), radius: 14)
            }
            .buttonStyle(PressableStyle())
            if !vm.isLive {
                roundButton("goforward.10", size: 26) {
                    vm.skip(seconds: 10)
                    scheduleHide()
                }
            } else if !isCatchUp {
                roundButton("chevron.down", size: 26) {
                    zap(1)
                    scheduleHide()
                }
                .accessibilityLabel("Volgende zender")
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            if vm.showNextPill {
                HStack {
                    Spacer()
                    nextPillButton
                }
            }
            if !vm.isLive, vm.durationMs > 0, let end = endTime {
                HStack {
                    Spacer()
                    Text("Eindigt om \(end)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            HStack(spacing: 12) {
                Text(format(ms: scrubbing ? Int(scrubValue * Double(vm.durationMs)) : vm.timeMs))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 56, alignment: .leading)

                Slider(
                    value: Binding(get: { scrubbing ? scrubValue : vm.position },
                                   set: { scrubValue = $0 }),
                    in: 0...1,
                    onEditingChanged: { editing in
                        if editing {
                            Haptics.selection()
                            scrubValue = vm.position
                            scrubbing = true
                            hideToken += 1
                        } else {
                            vm.seek(to: scrubValue)
                            Haptics.tap()
                            scrubbing = false
                            scheduleHide()
                        }
                    }
                )
                .tint(Theme.accent)

                Text("-" + format(ms: scrubbing ? Int((1 - scrubValue) * Double(vm.durationMs)) : vm.remainingMs))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 56, alignment: .trailing)
            }
        }
    }

    /// Kloktijd waarop de film of aflevering afgelopen is (rekening houdend met de afspeelsnelheid).
    private var endTime: String? {
        let remaining = Double(vm.remainingMs) / 1000 / Double(max(vm.rate, 0.1))
        guard remaining > 0 else { return nil }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date().addingTimeInterval(remaining))
    }

    private var nextPillButton: some View {
        Button {
            vm.playNext()
        } label: {
            Label("Volgende aflevering", systemImage: "forward.fill")
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(Color.white, in: Capsule())
                .foregroundStyle(.black)
                .shadow(radius: 8)
        }
        .buttonStyle(PressableStyle())
    }

    private func countdownOverlay(seconds: Int, next: MediaEntry) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Volgende aflevering over \(seconds)")
                        .font(.headline)
                        .contentTransition(.numericText())
                    Text(next.playerSubtitle ?? next.episodeCode)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(2)
                    HStack(spacing: 10) {
                        Button {
                            vm.playNext()
                        } label: {
                            Label("Nu afspelen", systemImage: "play.fill")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Color.white, in: Capsule())
                                .foregroundStyle(.black)
                        }
                        Button("Sluiten") { playback.close() }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
                .foregroundStyle(.white)
                .padding(18)
                .frame(maxWidth: 360, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .padding(28)
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.yellow)
            Text(message)
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .frame(maxWidth: 420)
            HStack(spacing: 12) {
                Button {
                    vm.retry()
                } label: {
                    Label("Opnieuw proberen", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Theme.gradient, in: Capsule())
                        .foregroundStyle(.white)
                }
                Button("Sluiten") { playback.close() }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
        .padding(30)
    }

    private func roundButton(_ icon: String, size: CGFloat = 17, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size * 2.4, height: size * 2.4)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - Helpers

    private func toggleControls() {
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard token == hideToken, vm.isPlaying, !scrubbing, activeSheet == nil else { return }
            withAnimation(.easeInOut(duration: 0.3)) { showControls = false }
        }
    }

    private func format(ms: Int) -> String {
        let total = max(0, ms / 1000)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

struct TrackSelectionSheet: View {
    @ObservedObject var vm: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var savedText: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Audio") {
                    if vm.audioTracks.isEmpty {
                        Text("Geen extra audiosporen gevonden").foregroundStyle(.secondary)
                    }
                    ForEach(vm.audioTracks) { track in
                        trackRow(track.name, selected: track.id == vm.currentAudio) { vm.selectAudio(track.id) }
                    }
                }

                Section("Ondertiteling") {
                    trackRow("Uit", selected: vm.currentSubtitle == nil) { vm.selectSubtitle(nil) }
                    ForEach(vm.subtitleTracks) { track in
                        trackRow(track.name, selected: track.id == vm.currentSubtitle) { vm.selectSubtitle(track.id) }
                    }
                }

                Section {
                    SubtitleStyleEditor { vm.previewSubtitleStyle() }
                } header: {
                    Text("Weergave ondertitels")
                } footer: {
                    Text("Geldt voor dit profiel en voor alles wat je hierna kijkt.")
                }

                if let season = vm.currentSeason {
                    Section {
                        Button {
                            Haptics.success()
                            withAnimation { savedText = vm.rememberForSeason(allSeasons: false) }
                        } label: {
                            Label("Onthoud voor \(Series.seasonTitle(season).lowercased())", systemImage: "pin.fill")
                        }
                        Button {
                            Haptics.success()
                            withAnimation { savedText = vm.rememberForSeason(allSeasons: true) }
                        } label: {
                            Label("Onthoud voor alle seizoenen", systemImage: "square.stack.3d.up.fill")
                        }
                    } header: {
                        Text("Voorkeur opslaan")
                    } footer: {
                        Text(savedText.map { "Opgeslagen – \($0)" } ??
                             "Elke aflevering start dan automatisch met deze audio en ondertiteling.")
                    }
                }
            }
            .navigationTitle("Audio & ondertiteling")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .onDisappear { vm.commitSubtitleStyle() }
    }

    private func trackRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                        .fontWeight(.bold)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .animation(.spring(response: 0.3), value: selected)
    }
}

/// Afspeelopties: slaaptimer en snelheid in een stabiel paneel.
struct PlaybackOptionsSheet: View {
    @ObservedObject var vm: PlayerController
    @Environment(\.dismiss) private var dismiss

    static func rateLabel(_ r: Float) -> String {
        r == 1 ? "Normaal" : String(format: "%gx", r).replacingOccurrences(of: ".", with: ",")
    }

    private let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]
    private let minutes = [15, 30, 45, 60, 90]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(minutes, id: \.self) { m in
                        row("\(m) minuten", selected: false) {
                            vm.setSleepTimer(minutes: m)
                            dismiss()
                        }
                    }
                    if !vm.isLive {
                        row("Aan het einde van deze \(vm.entry.kind == .episode ? "aflevering" : "film")",
                            selected: vm.sleepAtEpisodeEnd) {
                            vm.setSleepAtEpisodeEnd()
                            dismiss()
                        }
                    }
                    if vm.sleepLabel != nil {
                        Button(role: .destructive) {
                            vm.setSleepTimer(minutes: nil)
                        } label: {
                            Label("Slaaptimer uitzetten", systemImage: "moon.zzz")
                        }
                    }
                } header: {
                    Text("Slaaptimer")
                } footer: {
                    if let label = vm.sleepLabel { Text("Actief: \(label)") }
                }

                if !vm.isLive {
                    Section("Afspeelsnelheid") {
                        Picker("Snelheid", selection: Binding(get: { vm.rate }, set: { vm.setRate($0) })) {
                            ForEach(rates, id: \.self) { r in
                                Text(Self.rateLabel(r)).tag(r)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
            .navigationTitle("Afspeelopties")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Theme.accent).fontWeight(.bold)
                }
            }
        }
    }
}


// MARK: - Afleveringen in de speler

struct PlayerEpisodesSheet: View {
    let current: MediaEntry
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var userData: UserDataStore
    @EnvironmentObject private var playback: PlaybackCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var season: Int?

    private var series: Series? {
        current.seriesKey.flatMap { library.library.seriesByKey[$0] }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let series {
                    let selected = season ?? current.season ?? series.seasonNumbers.first ?? 1
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                if series.seasonNumbers.count > 1 {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(series.seasonNumbers, id: \.self) { n in
                                                Button {
                                                    Haptics.selection()
                                                    season = n
                                                } label: {
                                                    Text(series.title(forSeason: n))
                                                        .font(.subheadline.weight(.semibold))
                                                        .lineLimit(1)
                                                        .padding(.horizontal, 14).padding(.vertical, 8)
                                                        .background(Capsule().fill(n == selected ? Color.white : Theme.card))
                                                        .foregroundStyle(n == selected ? Color.black : Color.white)
                                                }
                                                .buttonStyle(PressableStyle(scale: 0.95))
                                            }
                                        }
                                        .padding(.horizontal)
                                    }
                                }
                                LazyVStack(spacing: 10) {
                                    ForEach(series.episodes(in: selected)) { ep in
                                        Button {
                                            guard ep.url != current.url else { return }
                                            Haptics.press()
                                            dismiss()
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { playback.play(ep) }
                                        } label: {
                                            EpisodeRow(episode: ep, fallbackImage: series.poster)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                        .strokeBorder(ep.url == current.url ? Theme.accent2 : .clear, lineWidth: 2)
                                                )
                                        }
                                        .buttonStyle(PressableStyle(scale: 0.98))
                                        .foregroundStyle(.white)
                                        .id(ep.url)
                                    }
                                }
                                .padding(.horizontal)
                            }
                            .padding(.vertical, 12)
                        }
                        .onAppear { proxy.scrollTo(current.url, anchor: .center) }
                    }
                    .navigationTitle(series.name)
                } else {
                    EmptyStateView(icon: "rectangle.stack", title: "Geen afleveringen",
                                   message: "Deze aflevering hoort niet bij een serie in je bibliotheek.")
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}
