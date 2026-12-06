import SwiftUI
import UIKit
import AVFoundation

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

/// Het officiële Kronix-logo (uit de asset catalog).
struct KronixMonogram: View {
    var body: some View {
        Image("KronixLogo")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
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

/// Filmische intro: lichtstralen, inslag met schokgolf en vonken, glans, letter-voor-letter
/// woordmerk en een zoom door blauwe linten de app in. Tik om over te slaan.
struct SplashView: View {
    let onFinish: () -> Void

    private struct Particle: Identifiable {
        let id: Int
        let angle: Double
        let distance: CGFloat
        let size: CGFloat
        let brightness: Double
    }

    private struct Strand: Identifiable {
        let id: Int
        let x: CGFloat
        let width: CGFloat
        let hue: Double
        let brightness: Double
        let delay: Double
    }

    @State private var particles: [Particle] = (0..<42).map { i in
        Particle(id: i, angle: Double.random(in: 0..<(2 * .pi)), distance: CGFloat.random(in: 120...320),
                 size: CGFloat.random(in: 2...5), brightness: Double.random(in: 0.7...1))
    }
    @State private var strands: [Strand] = (0..<44).map { i in
        Strand(id: i, x: CGFloat.random(in: -1...1), width: CGFloat.random(in: 3...16),
               hue: Double.random(in: 0.58...0.66), brightness: Double.random(in: 0.45...1),
               delay: Double.random(in: 0...0.18))
    }

    @State private var beams = false
    @State private var impact = false
    @State private var flash = false
    @State private var ring = false
    @State private var burst = false
    @State private var glow = false
    @State private var shine = false
    @State private var letters = 0
    @State private var tag = false
    @State private var tunnel = false
    @State private var zoom = false
    @State private var fadeOut = false
    @State private var done = false
    @State private var sound: AVAudioPlayer?

    private let word = Array("KRONIX")
    private let beamAngles: [Double] = [-28, 14, 152]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Gloed achter het logo
            RadialGradient(colors: [Theme.accent.opacity(glow ? 0.55 : 0), Theme.accent.opacity(glow ? 0.12 : 0), .clear],
                           center: .center, startRadius: 4, endRadius: 420)
                .ignoresSafeArea()
                .scaleEffect(zoom ? 2.2 : 1)

            // Lichtstralen die naar het midden schieten
            ForEach(0..<beamAngles.count, id: \.self) { i in
                Capsule()
                    .fill(LinearGradient(colors: [.clear, Theme.accent2, .white, Theme.accent2, .clear],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: 520, height: CGFloat(2 + i))
                    .blur(radius: 0.6)
                    .offset(x: beams ? 0 : (i % 2 == 0 ? -900 : 900))
                    .rotationEffect(.degrees(beamAngles[i]))
                    .opacity(impact ? 0 : (beams ? 1 : 0))
                    .blendMode(.screen)
            }

            // Blauwe linten voor de zoom
            ZStack {
                ForEach(strands) { s in
                    Rectangle()
                        .fill(LinearGradient(colors: [Color(hue: s.hue, saturation: 0.9, brightness: s.brightness),
                                                      Color(hue: s.hue, saturation: 1, brightness: s.brightness * 0.35)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: s.width, height: 2000)
                        .offset(x: s.x * (tunnel ? 700 : 30))
                        .scaleEffect(x: tunnel ? 5 : 0.2, y: 1)
                        .opacity(tunnel ? 0.95 : 0)
                        .animation(.easeIn(duration: 0.55).delay(s.delay), value: tunnel)
                }
            }
            .blendMode(.screen)

            // Schokgolven
            ForEach(0..<2, id: \.self) { i in
                Circle()
                    .stroke(i == 0 ? Theme.accent2 : Color.white, lineWidth: i == 0 ? 3 : 1.5)
                    .frame(width: 160, height: 160)
                    .scaleEffect(ring ? (i == 0 ? 4.2 : 3) : 0.4)
                    .opacity(ring ? 0 : (impact ? 0.9 : 0))
                    .animation(.easeOut(duration: i == 0 ? 1.0 : 0.75), value: ring)
            }

            // Vonken
            ForEach(particles) { p in
                Circle()
                    .fill(Color(hue: 0.6, saturation: 0.5, brightness: p.brightness))
                    .frame(width: p.size, height: p.size)
                    .shadow(color: Theme.accent2, radius: 4)
                    .offset(x: burst ? CGFloat(cos(p.angle)) * p.distance : 0,
                            y: burst ? CGFloat(sin(p.angle)) * p.distance : 0)
                    .opacity(burst ? 0 : (impact ? 1 : 0))
                    .animation(.easeOut(duration: 1.3), value: burst)
            }

            // Logo + woordmerk
            VStack(spacing: 28) {
                KronixMonogram()
                    .frame(width: 156, height: 156)
                    .overlay {
                        GeometryReader { geo in
                            LinearGradient(colors: [.clear, .white.opacity(0.75), .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: geo.size.width * 0.4)
                                .rotationEffect(.degrees(22))
                                .offset(x: shine ? geo.size.width * 1.4 : -geo.size.width * 0.9)
                        }
                        .mask(KronixMonogram())
                        .allowsHitTesting(false)
                    }
                    .overlay {
                        Color.white
                            .mask(KronixMonogram())
                            .opacity(flash ? 0.9 : 0)
                    }
                    .shadow(color: Theme.accent2.opacity(glow ? 0.9 : 0), radius: 34)
                    .scaleEffect(impact ? 1 : 1.9)
                    .blur(radius: impact ? 0 : 18)
                    .opacity(impact ? 1 : 0)

                HStack(spacing: 14) {
                    HStack(spacing: letters >= word.count ? 3 : 16) {
                        ForEach(Array(word.enumerated()), id: \.offset) { index, ch in
                            Text(String(ch))
                                .font(.system(size: 38, weight: .black))
                                .fontWidth(.condensed)
                                .foregroundStyle(Theme.gradient)
                                .opacity(index < letters ? 1 : 0)
                                .offset(y: index < letters ? 0 : 18)
                                .blur(radius: index < letters ? 0 : 6)
                        }
                    }
                    .shadow(color: Theme.accent.opacity(0.7), radius: 12)
                    Text("IPTV")
                        .font(.system(size: 15, weight: .heavy))
                        .tracking(3)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(Theme.accent2, lineWidth: 1.5))
                        .opacity(tag ? 1 : 0)
                        .scaleEffect(tag ? 1 : 0.6)
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: letters)
                .animation(.spring(response: 0.4, dampingFraction: 0.6), value: tag)
            }
            .scaleEffect(zoom ? 9 : 1)
            .opacity(zoom ? 0 : 1)

            // Eindflits
            Color.white
                .ignoresSafeArea()
                .opacity(fadeOut ? 0 : (zoom ? 0.18 : 0))
                .allowsHitTesting(false)
        }
        .opacity(fadeOut ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { finish(skipped: true) }
        .onAppear(perform: run)
    }

    private func run() {
        playSound()
        withAnimation(.easeIn(duration: 0.8)) { beams = true }

        after(0.85) {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            withAnimation(.spring(response: 0.55, dampingFraction: 0.62)) { impact = true }
            withAnimation(.easeOut(duration: 0.08)) { flash = true }
            ring = true
            burst = true
            withAnimation(.easeOut(duration: 0.9)) { glow = true }
        }
        after(1.0) { withAnimation(.easeOut(duration: 0.35)) { flash = false } }
        after(1.2) { withAnimation(.easeInOut(duration: 0.9)) { shine = true } }
        for i in 1...word.count {
            after(1.3 + Double(i) * 0.07) { letters = i }
        }
        after(1.85) {
            tag = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        after(2.4) {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            tunnel = true
            withAnimation(.easeIn(duration: 0.6)) { zoom = true }
        }
        after(3.0) { finish(skipped: false) }
    }

    private func finish(skipped: Bool) {
        guard !done else { return }
        done = true
        if skipped { sound?.setVolume(0, fadeDuration: 0.3) }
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
        player.volume = 0.9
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
