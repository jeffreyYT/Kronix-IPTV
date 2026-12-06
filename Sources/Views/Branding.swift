import SwiftUI
import UIKit

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

/// De Kronix-"K" als losse lint-delen, zodat hij geanimeerd kan worden.
private struct KPiece: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
        path.closeSubpath()
        return path
    }
}

private enum KGeometry {
    private static func n(_ list: [(CGFloat, CGFloat)]) -> [CGPoint] {
        list.map { CGPoint(x: $0.0 / 1024, y: $0.1 / 1024) }
    }
    static let stem = n([(286, 180), (446, 180), (446, 844), (286, 844)])
    static let arm = n([(446, 575), (660, 180), (830, 180), (560, 640)])
    static let leg = n([(446, 455), (566, 385), (840, 844), (668, 844)])
}

struct KronixMonogram: View {
    var stem = true
    var arm = true
    var leg = true

    private var bright: LinearGradient {
        LinearGradient(colors: [Color(red: 0.55, green: 0.4, blue: 1.0), Color(red: 0.0, green: 0.82, blue: 1.0)],
                       startPoint: .top, endPoint: .bottom)
    }

    private var dark: LinearGradient {
        LinearGradient(colors: [Color(red: 0.27, green: 0.18, blue: 0.63), Color(red: 0.0, green: 0.37, blue: 0.59)],
                       startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            ZStack {
                KPiece(points: KGeometry.arm)
                    .fill(dark)
                    .opacity(arm ? 1 : 0)
                    .offset(x: arm ? 0 : s * 0.25, y: arm ? 0 : -s * 0.25)

                KPiece(points: KGeometry.stem)
                    .fill(bright)
                    .scaleEffect(x: 1, y: stem ? 1 : 0.001, anchor: .bottom)

                KPiece(points: KGeometry.leg)
                    .fill(Color.black.opacity(0.55))
                    .blur(radius: s * 0.02)
                    .offset(x: s * 0.014, y: -s * 0.004)
                    .opacity(leg ? 1 : 0)

                KPiece(points: KGeometry.leg)
                    .fill(bright)
                    .opacity(leg ? 1 : 0)
                    .offset(x: leg ? 0 : s * 0.25, y: leg ? 0 : s * 0.25)
            }
            .shadow(color: Theme.accent.opacity(0.45), radius: s * 0.06)
        }
        .aspectRatio(1, contentMode: .fit)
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

/// Intro bij het opstarten: de K bouwt zich op, het woordmerk verschijnt en alles zoomt de app in.
struct SplashView: View {
    let onFinish: () -> Void

    @State private var stem = false
    @State private var arm = false
    @State private var leg = false
    @State private var word = false
    @State private var glow = false
    @State private var zoom = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(glow ? 0.35 : 0), .clear],
                           center: .center, startRadius: 5, endRadius: 380)
                .ignoresSafeArea()

            VStack(spacing: 24) {
                KronixMonogram(stem: stem, arm: arm, leg: leg)
                    .frame(width: 150, height: 150)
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
            (0.10, { withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { stem = true } }),
            (0.35, { withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { arm = true } }),
            (0.55, { withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { leg = true } }),
            (0.70, { withAnimation(.easeOut(duration: 0.6)) { glow = true } }),
            (0.85, { withAnimation(.easeOut(duration: 0.45)) { word = true } }),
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
