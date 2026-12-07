import SwiftUI
import UIKit
import AVFoundation
import CoreHaptics

/// Trilfeedback (Taptic Engine) voor de hele app, centraal op één plek.
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigidGen = UIImpactFeedbackGenerator(style: .rigid)
    private static let selectionGen = UISelectionFeedbackGenerator()
    private static let notify = UINotificationFeedbackGenerator()

    /// Licht tikje: knoppen, overslaan.
    static func tap() { light.impactOccurred() }
    /// Stevige tik: afspelen starten, profiel kiezen.
    static func press() { medium.impactOccurred() }
    /// Zacht: mini-player in- en uitklappen.
    static func gentle() { soft.impactOccurred(intensity: 0.8) }
    /// Kort en strak: aan/uit-acties zoals beeld-in-beeld.
    static func rigid() { rigidGen.impactOccurred(intensity: 0.7) }
    /// Klikje bij het wisselen van keuze: tabbladen, categorieën, seizoenen, sporen.
    static func selection() { selectionGen.selectionChanged() }
    static func success() { notify.notificationOccurred(.success) }
    static func warning() { notify.notificationOccurred(.warning) }
    static func error() { notify.notificationOccurred(.error) }
}

// MARK: - Kronix-logo als vector (uit kronix-logo.svg)

/// Eén vlak van het logo in SVG-coördinaten; wordt geschaald naar het vierkante kader.
private struct LogoPiece: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(points.map { LogoGeometry.map($0, in: rect) })
        path.closeSubpath()
        return path
    }
}

private enum LogoGeometry {
    // Omhullende van het logo in het SVG: x 97…1303, y 172…1228 → vierkant van 1206 breed.
    static let minX: CGFloat = 97
    static let minY: CGFloat = 172 - 75
    static let side: CGFloat = 1206

    static func map(_ p: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + (p.x - minX) / side * rect.width,
                y: rect.minY + (p.y - minY) / side * rect.height)
    }

    static func unit(_ x: CGFloat, _ y: CGFloat) -> UnitPoint {
        UnitPoint(x: (x - minX) / side, y: (y - minY) / side)
    }

    private static func pts(_ list: [(CGFloat, CGFloat)]) -> [CGPoint] { list.map { CGPoint(x: $0.0, y: $0.1) } }

    static let bar = pts([(97, 172), (343, 172), (343, 923), (97, 923)])
    static let barShadow = pts([(343, 676), (780, 243), (1030, 243), (97, 1228), (97, 920)])
    static let diag = pts([(97, 920), (780, 243), (1030, 243), (97, 1228)])
    static let xBack = pts([(352.9, 1228), (584.9, 1228), (1284.9, 491), (1052.9, 491)])
    static let xFront = pts([(700.9, 656), (1302.9, 1228), (1012.9, 1228), (563.4, 800.7)])
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Het Kronix-logo, scherp op elk formaat. De delen kunnen los worden ingeschoven voor de intro.
struct KronixLogoView: View {
    var bar = true
    var diag = true
    var xBack = true
    var xFront = true

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            let shadow = Color(hex: 0x000A40)
            ZStack {
                // Verticale balk + zachte schaduw van de diagonaal erop
                ZStack {
                    LogoPiece(points: LogoGeometry.bar)
                        .fill(LinearGradient(colors: [Color(hex: 0x004EFF), Color(hex: 0x0526A8)],
                                             startPoint: LogoGeometry.unit(0, 172), endPoint: LogoGeometry.unit(0, 923)))
                    LogoPiece(points: LogoGeometry.barShadow)
                        .fill(shadow)
                        .blur(radius: s * 10 / 1206)
                        .opacity(diag ? 0.35 : 0)
                        .mask(LogoPiece(points: LogoGeometry.bar))
                }
                .opacity(bar ? 1 : 0)
                .offset(y: bar ? 0 : s * 0.09)

                LogoPiece(points: LogoGeometry.diag)
                    .fill(LinearGradient(stops: [
                        .init(color: Color(hex: 0x0057FF), location: 0),
                        .init(color: Color(hex: 0x0049FF), location: 0.45),
                        .init(color: Color(hex: 0x0A1F8F), location: 1)
                    ], startPoint: LogoGeometry.unit(1030, 243), endPoint: LogoGeometry.unit(97, 1228)))
                    .opacity(diag ? 1 : 0)
                    .offset(x: diag ? 0 : s * 0.08, y: diag ? 0 : -s * 0.08)

                // X: achterste streep + schaduw van de voorste
                ZStack {
                    LogoPiece(points: LogoGeometry.xBack)
                        .fill(LinearGradient(stops: [
                            .init(color: Color(hex: 0x0057FF), location: 0),
                            .init(color: Color(hex: 0x0045F5), location: 0.4),
                            .init(color: Color(hex: 0x0A1F8F), location: 1)
                        ], startPoint: LogoGeometry.unit(1284.9, 491), endPoint: LogoGeometry.unit(352.9, 1228)))
                    LogoPiece(points: LogoGeometry.xFront)
                        .fill(shadow)
                        .blur(radius: s * 10 / 1206)
                        .opacity(xFront ? 0.35 : 0)
                        .mask(LogoPiece(points: LogoGeometry.xBack))
                }
                .opacity(xBack ? 1 : 0)
                .offset(x: xBack ? 0 : s * 0.08, y: xBack ? 0 : -s * 0.08)

                LogoPiece(points: LogoGeometry.xFront)
                    .fill(LinearGradient(stops: [
                        .init(color: Color(hex: 0x0628A8), location: 0),
                        .init(color: Color(hex: 0x003CF0), location: 0.35),
                        .init(color: Color(hex: 0x004CFF), location: 1)
                    ], startPoint: LogoGeometry.unit(562.9, 728), endPoint: LogoGeometry.unit(1302.9, 1228)))
                    .opacity(xFront ? 1 : 0)
                    .offset(x: xFront ? 0 : s * 0.08, y: xFront ? 0 : s * 0.08)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Logo zoals overal in de app gebruikt.
struct KronixMonogram: View {
    var body: some View {
        KronixLogoView()
    }
}

/// Woordmerk "KRONIX" met een klein IPTV-label.
struct KronixWordmark: View {
    var size: CGFloat = 24
    var showTag = true

    var body: some View {
        HStack(alignment: .center, spacing: size * 0.28) {
            Text("KRONIX")
                .font(.system(size: size, weight: .black))
                .fontWidth(.condensed)
                .tracking(size * 0.05)
                .foregroundStyle(Theme.gradient)
                .shadow(color: Theme.accent.opacity(0.55), radius: size * 0.3)
            if showTag {
                Text("IPTV")
                    .font(.system(size: size * 0.42, weight: .heavy))
                    .tracking(size * 0.08)
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, size * 0.22)
                    .padding(.vertical, size * 0.07)
                    .overlay(Capsule().strokeBorder(Theme.accent2.opacity(0.85), lineWidth: 1.2))
            }
        }
    }
}

/// Logo linksboven in de app: K + woordmerk.
struct KronixToolbarLogo: View {
    var body: some View {
        HStack(spacing: 6) {
            KronixMonogram().frame(width: 28, height: 28)
            KronixWordmark(size: 20, showTag: false)
        }
    }
}

/// Trilpatroon voor de intro, precies gelijk met beeld en geluid (Core Haptics).
final class IntroHaptics {
    private var engine: CHHapticEngine?

    func play() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try CHHapticEngine()
            try engine.start()
            self.engine = engine
            let events = [
                // Zacht aanzwellend gezoem terwijl het logo oplicht
                CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.15)
                ], relativeTime: 0.15, duration: 0.85),
                // Fijne tikjes als de losse delen binnenschuiven
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                ], relativeTime: 0.45),
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.45),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                ], relativeTime: 0.65),
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.55),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                ], relativeTime: 0.83),
                // Het "klik" als het logo compleet is
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.9),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55)
                ], relativeTime: 1.05),
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)
                ], relativeTime: 1.17),
                // Fijn tikje als het woordmerk verschijnt
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.3),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.8)
                ], relativeTime: 1.45),
                // Zachte uitademing bij het openen van de app
                CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.25),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.1)
                ], relativeTime: 2.45, duration: 0.4)
            ]
            let rise = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: 0.15),
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.85, value: 1.0)
            ], relativeTime: 0.15)
            let fall = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: 1.0),
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.4, value: 0.0)
            ], relativeTime: 2.45)
            let pattern = try CHHapticPattern(events: events, parameterCurves: [rise, fall])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
        }
    }

    func stop() {
        engine?.stop(completionHandler: nil)
        engine = nil
    }
}

/// Ingetogen, premium intro: het logo licht op vanuit het donker en kantelt op zijn plek,
/// een zachte gloed en lichtglans, daarna het woordmerk en een rustige overgang naar de app.
/// Tik om over te slaan.
struct SplashView: View {
    let onFinish: () -> Void

    @State private var pieceBar = false
    @State private var pieceDiag = false
    @State private var pieceBack = false
    @State private var pieceFront = false
    @State private var settled = false
    @State private var bloom = false
    @State private var shine = false
    @State private var wordIn = false
    @State private var lineIn = false
    @State private var exit = false
    @State private var fadeOut = false
    @State private var done = false
    @State private var sound: AVAudioPlayer?
    @State private var haptics = IntroHaptics()

    /// Rustige "ease-out quint"-curve: snel op gang, heel zacht tot stilstand.
    private func smooth(_ duration: Double) -> Animation {
        .timingCurve(0.22, 1, 0.36, 1, duration: duration)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MatrixRain()
                .opacity(fadeOut ? 0 : 0.55)
                .ignoresSafeArea()

            RadialGradient(colors: [Color.black.opacity(0.85), Color.black.opacity(0.4), .clear],
                           center: .center, startRadius: 0, endRadius: 230)
                .ignoresSafeArea()

            RadialGradient(colors: [Theme.accent.opacity(bloom ? 0.20 : 0), .clear],
                           center: .center, startRadius: 0, endRadius: 380)
                .scaleEffect(bloom ? 1.15 : 0.8)
                .ignoresSafeArea()

            VStack(spacing: 34) {
                ZStack {
                    // Zachte gloed: vervaagde kopie van het logo
                    KronixMonogram()
                        .blur(radius: 26)
                        .opacity(bloom ? 0.55 : 0)
                        .scaleEffect(1.1)

                    KronixLogoView(bar: pieceBar, diag: pieceDiag, xBack: pieceBack, xFront: pieceFront)
                        .overlay {
                            GeometryReader { geo in
                                LinearGradient(colors: [.clear, .white.opacity(0.45), .clear],
                                               startPoint: .leading, endPoint: .trailing)
                                    .frame(width: geo.size.width * 0.35)
                                    .rotationEffect(.degrees(18))
                                    .offset(x: shine ? geo.size.width * 1.35 : -geo.size.width * 0.7)
                            }
                            .mask(KronixLogoView())
                            .allowsHitTesting(false)
                        }
                }
                .frame(width: 136, height: 136)

                VStack(spacing: 12) {
                    Text("KRONIX")
                        .font(.system(size: 26, weight: .heavy))
                        .fontWidth(.expanded)
                        .tracking(9)
                        .foregroundStyle(.white)
                        .opacity(wordIn ? 1 : 0)
                        .blur(radius: wordIn ? 0 : 8)
                        .offset(y: wordIn ? 0 : 10)

                    Capsule()
                        .fill(LinearGradient(colors: [.clear, Theme.accent2, .clear], startPoint: .leading, endPoint: .trailing))
                        .frame(width: lineIn ? 150 : 0, height: 1.5)

                    Text("IPTV")
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(10)
                        .foregroundStyle(.white.opacity(0.65))
                        .opacity(lineIn ? 1 : 0)
                }
            }
            .opacity(exit ? 0 : 1)
        }
        .opacity(fadeOut ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            Haptics.tap()
            finish(skipped: true)
        }
        .onAppear(perform: run)
    }

    private func run() {
        playSound()
        haptics.play()
        withAnimation(smooth(1.6)) { settled = true }
        after(0.12) { withAnimation(smooth(0.8)) { pieceBar = true } }
        after(0.32) { withAnimation(smooth(0.8)) { pieceDiag = true } }
        after(0.50) { withAnimation(smooth(0.8)) { pieceBack = true } }
        after(0.66) { withAnimation(smooth(0.8)) { pieceFront = true } }
        after(0.5) { withAnimation(.easeInOut(duration: 1.3)) { bloom = true } }
        after(1.05) { withAnimation(.easeInOut(duration: 1.1)) { shine = true } }
        after(1.15) { withAnimation(smooth(1.0)) { wordIn = true } }
        after(1.4) { withAnimation(smooth(0.9)) { lineIn = true } }
        after(2.3) { shine = false }
        after(2.35) { withAnimation(.easeInOut(duration: 1.0)) { shine = true } }
        after(3.5) { withAnimation(.easeIn(duration: 0.5)) { exit = true } }
        after(3.95) { finish(skipped: false) }
    }

    private func finish(skipped: Bool) {
        guard !done else { return }
        done = true
        if skipped {
            sound?.setVolume(0, fadeDuration: 0.3)
            haptics.stop()
        }
        withAnimation(.easeOut(duration: 0.35)) { fadeOut = true }
        after(0.36) {
            sound?.stop()
            onFinish()
        }
    }

    private func playSound() {
        guard UserDefaults.standard.object(forKey: "introSound") as? Bool ?? true,
              let url = Bundle.main.url(forResource: "intro", withExtension: "m4a"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.volume = 0.5
        player.prepareToPlay()
        player.play()
        sound = player
    }

    private func after(_ delay: Double, _ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
    }
}

// MARK: - Ondertitelstijl instellen

extension SubtitleColor {
    var swiftUIColor: Color {
        let (r, g, b) = rgb
        return Color(red: r, green: g, blue: b)
    }
}

/// Grootte, kleur en achtergrond van ondertitels, met een live voorbeeld.
struct SubtitleStyleEditor: View {
    @EnvironmentObject private var userData: UserDataStore
    var onChange: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            preview

            HStack(spacing: 12) {
                Text("Grootte").font(.subheadline.weight(.semibold))
                Spacer()
                sizeButton("textformat.size.smaller", delta: -10)
                Text("\(Int(userData.subtitleScale))%")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .frame(width: 54)
                    .contentTransition(.numericText())
                sizeButton("textformat.size.larger", delta: 10)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Kleur").font(.subheadline.weight(.semibold))
                HStack(spacing: 14) {
                    ForEach(SubtitleColor.allCases) { c in
                        Button {
                            Haptics.selection()
                            withAnimation(.spring(response: 0.3)) { userData.subtitleColor = c }
                            onChange()
                        } label: {
                            Circle()
                                .fill(c.swiftUIColor)
                                .frame(width: 32, height: 32)
                                .overlay(Circle().strokeBorder(Color.white, lineWidth: userData.subtitleColor == c ? 3 : 0))
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.3), lineWidth: 1))
                                .scaleEffect(userData.subtitleColor == c ? 1.12 : 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(c.label)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Achtergrond").font(.subheadline.weight(.semibold))
                Picker("Achtergrond", selection: Binding(get: { userData.subtitleBackground },
                                                         set: { userData.subtitleBackground = $0; onChange() })) {
                    ForEach(SubtitleBackground.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        .padding(.vertical, 6)
    }

    private var preview: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [Color(red: 0.2, green: 0.25, blue: 0.35), Color(red: 0.08, green: 0.1, blue: 0.14)],
                           startPoint: .top, endPoint: .bottom)
            Text("Zo zien je ondertitels eruit")
                .font(.system(size: 16 * userData.subtitleScale / 100, weight: .bold))
                .foregroundStyle(userData.subtitleColor.swiftUIColor)
                .shadow(color: .black.opacity(userData.subtitleBackground == .clear ? 0.9 : 0), radius: 2)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.black.opacity(userData.subtitleBackground.opacity), in: RoundedRectangle(cornerRadius: 4))
                .padding(.bottom, 14)
                .multilineTextAlignment(.center)
        }
        .frame(height: 110)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeInOut(duration: 0.2), value: userData.subtitleScale)
        .animation(.easeInOut(duration: 0.2), value: userData.subtitleBackground)
    }

    private func sizeButton(_ icon: String, delta: Double) -> some View {
        Button {
            let next = min(200, max(50, userData.subtitleScale + delta))
            if next == userData.subtitleScale { Haptics.warning() } else { Haptics.selection() }
            withAnimation(.spring(response: 0.3)) { userData.subtitleScale = next }
            onChange()
        } label: {
            Image(systemName: icon)
                .font(.headline)
                .frame(width: 40, height: 34)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }
}


// MARK: - Blauwe "Matrix"-regen achter de intro

struct MatrixRain: View {
    private struct Column {
        let x: CGFloat
        let speed: Double
        let offset: Double
        let length: Int
        let seed: Int
    }
    private static let glyphs = Array("01KXアイウエオカキクケコサシスセソ0123456789")
    @State private var columns: [Column] = []
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                Canvas { ctx, size in
                    let t = timeline.date.timeIntervalSince(start)
                    let cell: CGFloat = 16
                    let rows = Int(size.height / cell) + 1
                    for c in columns {
                        let head = Int((t * c.speed + c.offset).truncatingRemainder(dividingBy: Double(rows + c.length)))
                        for k in 0..<c.length {
                            let row = head - k
                            guard row >= 0 && row < rows else { continue }
                            let g = MatrixRain.glyphs[abs(c.seed &+ row &* 31 &+ Int(t * 6) * (k == 0 ? 1 : 0)) % MatrixRain.glyphs.count]
                            let alpha = k == 0 ? 1.0 : max(0, 0.8 - Double(k) / Double(c.length))
                            let color = k == 0 ? Color(red: 0.75, green: 0.88, blue: 1) : Theme.accent2
                            ctx.draw(Text(String(g)).font(.system(size: 13, weight: .medium, design: .monospaced))
                                        .foregroundColor(color.opacity(alpha)),
                                     at: CGPoint(x: c.x, y: CGFloat(row) * cell))
                        }
                    }
                }
            }
            .onAppear {
                guard columns.isEmpty else { return }
                let count = Int(geo.size.width / 16)
                columns = (0..<count).map { i in
                    Column(x: CGFloat(i) * 16 + 8, speed: Double.random(in: 8...20),
                           offset: Double.random(in: 0...60), length: Int.random(in: 6...18), seed: Int.random(in: 0...999))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
