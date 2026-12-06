import SwiftUI
import UIKit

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

/// Intro bij het opstarten: het logo komt binnen met een lichtglans, daarna het woordmerk,
/// en alles zoomt de app in.
struct SplashView: View {
    let onFinish: () -> Void

    @State private var logoIn = false
    @State private var shine = false
    @State private var glow = false
    @State private var word = false
    @State private var zoom = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(glow ? 0.45 : 0), .clear],
                           center: .center, startRadius: 5, endRadius: 380)
                .ignoresSafeArea()

            VStack(spacing: 26) {
                KronixMonogram()
                    .frame(width: 150, height: 150)
                    .overlay {
                        // Lichtglans die over het logo schuift
                        GeometryReader { geo in
                            LinearGradient(colors: [.clear, .white.opacity(0.55), .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: geo.size.width * 0.45)
                                .rotationEffect(.degrees(20))
                                .offset(x: shine ? geo.size.width * 1.3 : -geo.size.width * 0.8)
                        }
                        .mask(KronixMonogram())
                        .allowsHitTesting(false)
                    }
                    .shadow(color: Theme.accent.opacity(glow ? 0.8 : 0), radius: 30)
                    .scaleEffect(logoIn ? 1 : 0.55)
                    .opacity(logoIn ? 1 : 0)
                    .blur(radius: logoIn ? 0 : 12)

                KronixWordmark(size: 34)
                    .opacity(word ? 1 : 0)
                    .offset(y: word ? 0 : 14)
            }
            .scaleEffect(zoom ? 7 : 1)
            .opacity(zoom ? 0 : 1)
        }
        .allowsHitTesting(!zoom)
        .onAppear(perform: run)
    }

    private func run() {
        let steps: [(Double, () -> Void)] = [
            (0.05, { withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { logoIn = true } }),
            (0.45, { withAnimation(.easeInOut(duration: 0.7)) { shine = true } }),
            (0.55, { withAnimation(.easeOut(duration: 0.6)) { glow = true } }),
            (0.80, { withAnimation(.easeOut(duration: 0.45)) { word = true } }),
            (1.75, { withAnimation(.easeIn(duration: 0.45)) { zoom = true } }),
            (2.20, { onFinish() })
        ]
        for (delay, action) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
        }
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
