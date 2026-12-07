import SwiftUI
import AVFoundation

/// "Wie kijkt er?" – profielkiezer zoals bij Netflix.
struct ProfilePickerView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @State private var appeared = false
    @State private var chosen: UUID?
    @State private var editing = false
    @State private var editor: EditorTarget?

    private enum EditorTarget: Identifiable {
        case new
        case edit(Profile)
        var id: String {
            switch self {
            case .new: return "new"
            case .edit(let p): return p.id.uuidString
            }
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 26)]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(0.25), .clear], center: .top, startRadius: 10, endRadius: 500)
                .ignoresSafeArea()

            VStack(spacing: 34) {
                HStack {
                    KronixWordmark(size: 26)
                    Spacer()
                    Button(editing ? "Klaar" : "Beheren") {
                        withAnimation(.spring(response: 0.35)) { editing.toggle() }
                    }
                    .font(.headline)
                    .foregroundStyle(.white)
                }
                .padding(.horizontal, 24)

                Spacer(minLength: 0)

                Text(editing ? "Profielen beheren" : "Wie kijkt er?")
                    .font(.largeTitle.weight(.bold))
                    .contentTransition(.opacity)

                LazyVGrid(columns: columns, spacing: 28) {
                    ForEach(Array(profiles.profiles.enumerated()), id: \.element.id) { index, profile in
                        profileTile(profile)
                            .scaleEffect(appeared ? (chosen == profile.id ? 1.12 : 1) : 0.6)
                            .opacity(appeared ? (chosen == nil || chosen == profile.id ? 1 : 0.25) : 0)
                            .animation(.spring(response: 0.5, dampingFraction: 0.75).delay(appeared && chosen == nil ? Double(index) * 0.06 : 0),
                                       value: appeared)
                            .animation(.spring(response: 0.4, dampingFraction: 0.7), value: chosen)
                    }
                    if profiles.profiles.count < 6 {
                        Button {
                            Haptics.tap()
                            editor = .new
                        } label: {
                            VStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [6]))
                                    .frame(width: 104, height: 104)
                                    .overlay(Image(systemName: "plus").font(.system(size: 34, weight: .semibold)))
                                Text("Toevoegen")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(PressableStyle())
                        .foregroundStyle(.white)
                        .opacity(appeared ? 1 : 0)
                        .animation(.easeOut(duration: 0.4).delay(0.3), value: appeared)
                    }
                }
                .padding(.horizontal, 30)

                Spacer(minLength: 0)
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
        }
        .onAppear {
            chosen = nil
            appeared = false
            DispatchQueue.main.async { appeared = true }
        }
        .sheet(item: $editor) { target in
            switch target {
            case .new: ProfileEditorSheet(existing: nil)
            case .edit(let profile): ProfileEditorSheet(existing: profile)
            }
        }
    }

    private func profileTile(_ profile: Profile) -> some View {
        Button {
            if editing {
                Haptics.tap()
                editor = .edit(profile)
            } else {
                choose(profile)
            }
        } label: {
            VStack(spacing: 10) {
                ProfileAvatar(profile: profile, size: 104)
                    .overlay {
                        if editing {
                            RoundedRectangle(cornerRadius: 104 * 0.18, style: .continuous)
                                .fill(.black.opacity(0.45))
                                .overlay(Image(systemName: "pencil").font(.system(size: 30, weight: .bold)))
                                .transition(.opacity)
                        }
                    }
                    .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
                Text(profile.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(profile.id == profiles.activeID ? Color.white : Color.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }

    private func choose(_ profile: Profile) {
        Haptics.press()
        ClickSound.play()
        chosen = profile.id
        let atLaunch = profiles.launchPick
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            profiles.select(profile)
            if atLaunch {
                profiles.launchPick = false
                profiles.playIntro = UserDefaults.standard.object(forKey: "introEnabled") as? Bool ?? true
            }
            withAnimation(.easeInOut(duration: 0.35)) { profiles.showPicker = false }
        }
    }
}

/// Korte "klik" bij het kiezen van een profiel.
enum ClickSound {
    private static var player: AVAudioPlayer?

    static func play() {
        guard UserDefaults.standard.object(forKey: "introSound") as? Bool ?? true,
              let url = Bundle.main.url(forResource: "click", withExtension: "m4a"),
              let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.volume = 0.8
        p.prepareToPlay()
        p.play()
        player = p
    }
}

struct ProfileEditorSheet: View {
    let existing: Profile?
    @EnvironmentObject private var profiles: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = "😎"
    @State private var colorIndex = 0
    @State private var confirmDelete = false

    private var preview: Profile {
        Profile(id: existing?.id ?? UUID(), name: name, emoji: emoji, colorIndex: colorIndex)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    ProfileAvatar(profile: preview, size: 120)
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
                        .animation(.spring(response: 0.35), value: colorIndex)
                        .animation(.spring(response: 0.35), value: emoji)
                        .padding(.top, 10)

                    TextField("Naam", text: $name)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Kleur").font(.headline).padding(.horizontal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(0..<ProfileStore.palette.count, id: \.self) { i in
                                    Button {
                                        colorIndex = i
                                    } label: {
                                        ProfileAvatar(profile: Profile(name: "", emoji: "", colorIndex: i), size: 44)
                                            .overlay {
                                                if colorIndex == i {
                                                    RoundedRectangle(cornerRadius: 44 * 0.18, style: .continuous)
                                                        .strokeBorder(.white, lineWidth: 3)
                                                }
                                            }
                                    }
                                    .buttonStyle(PressableStyle())
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Avatar").font(.headline).padding(.horizontal)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                            ForEach(Profile.emojis, id: \.self) { e in
                                Button {
                                    emoji = e
                                } label: {
                                    Text(e)
                                        .font(.system(size: 30))
                                        .frame(maxWidth: .infinity, minHeight: 50)
                                        .background(emoji == e ? Theme.accent.opacity(0.35) : Theme.card,
                                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(PressableStyle())
                            }
                        }
                        .padding(.horizontal)
                    }

                    if existing != nil && profiles.profiles.count > 1 {
                        Button("Profiel verwijderen", role: .destructive) { confirmDelete = true }
                            .padding(.top, 8)
                    }
                }
                .padding(.bottom, 30)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(existing == nil ? "Nieuw profiel" : "Profiel bewerken")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuleren") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Opslaan") {
                        if var p = existing {
                            p.name = name.isEmpty ? p.name : name
                            p.emoji = emoji
                            p.colorIndex = colorIndex
                            profiles.update(p)
                        } else {
                            _ = profiles.add(name: name, emoji: emoji, colorIndex: colorIndex)
                        }
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .confirmationDialog("Profiel verwijderen?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Verwijderen", role: .destructive) {
                    if let p = existing { profiles.delete(p) }
                    dismiss()
                }
            } message: {
                Text("Favorieten, kijkgeschiedenis en taalvoorkeuren van dit profiel worden gewist.")
            }
            .onAppear {
                if let p = existing {
                    name = p.name
                    emoji = p.emoji
                    colorIndex = p.colorIndex
                } else {
                    emoji = Profile.emojis.randomElement() ?? "😎"
                    colorIndex = Int.random(in: 0..<ProfileStore.palette.count)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
