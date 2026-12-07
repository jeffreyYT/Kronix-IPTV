import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Standaard veeranimatie van de app.
let kronixSpring = Animation.spring(response: 0.45, dampingFraction: 0.86)

enum Theme {
    // Kleuren uit het Kronix-logo
    static let accent = Color(red: 0.0, green: 0.32, blue: 1.0)
    static let accent2 = Color(red: 0.25, green: 0.62, blue: 1.0)
    static let background = Color(red: 0.05, green: 0.05, blue: 0.08)
    static let card = Color(red: 0.12, green: 0.12, blue: 0.17)

    static var gradient: LinearGradient {
        LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static let posterColumns = [GridItem(.adaptive(minimum: 108, maximum: 170), spacing: 14)]
}

struct RemoteImage: View {
    let url: String?
    var contentMode: ContentMode = .fill
    var fallbackText = ""
    var maxPixel: CGFloat = 360

    @State private var loaded: UIImage?

    var body: some View {
        let image = loaded ?? ImagePipeline.shared.cached(url, maxPixel: maxPixel)
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let s = url, !s.isEmpty, let u = URL(string: s) else {
            loaded = nil
            return
        }
        if let hit = ImagePipeline.shared.cached(s, maxPixel: maxPixel) {
            loaded = hit
            return
        }
        loaded = nil
        guard let image = await ImagePipeline.shared.load(u, maxPixel: maxPixel), !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.25)) { loaded = image }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Theme.card, Theme.accent.opacity(0.3)], startPoint: .top, endPoint: .bottom)
            Text(initials)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white.opacity(0.7))
                .padding(4)
        }
    }

    private var initials: String {
        String(fallbackText.split(separator: " ").prefix(2).compactMap { $0.first }).uppercased()
    }
}

/// Knop die subtiel indrukt; voor kaarten en bedieningsknoppen.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension View {
    /// Zoom-overgang van cover naar detailpagina (iOS 18+), anders de standaard overgang.
    @ViewBuilder
    func zoomSource(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func zoomDestination(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}

struct ProfileAvatar: View {
    let profile: Profile
    var size: CGFloat = 96

    var body: some View {
        let c = ProfileStore.palette[profile.colorIndex % ProfileStore.palette.count]
        RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: c.0, green: c.1, blue: c.2), Color(red: c.3, green: c.4, blue: c.5)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Text(profile.emoji).font(.system(size: size * 0.5)))
            .overlay(alignment: .bottom) {
                if profile.isKids && size >= 60 {
                    Text("KIDS")
                        .font(.system(size: size * 0.11, weight: .black))
                        .tracking(1.5)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(.white))
                        .foregroundStyle(Theme.accent)
                        .padding(.bottom, size * 0.07)
                }
            }
    }
}

/// Profielknop rechtsboven: opent een stabiel paneel (geen uitklapmenu dat kan haperen).
struct ProfileToolbarButton: View {
    @EnvironmentObject private var profiles: ProfileStore
    @State private var showSheet = false

    var body: some View {
        Button {
            Haptics.tap()
            showSheet = true
        } label: {
            if let p = profiles.active {
                ProfileAvatar(profile: p, size: 32)
            } else {
                Image(systemName: "person.crop.circle").font(.title2)
            }
        }
        .buttonStyle(PressableStyle())
        .sheet(isPresented: $showSheet) {
            ProfileSwitcherSheet()
                .presentationDetents([.height(340), .medium])
                .presentationDragIndicator(.visible)
        }
    }
}

struct ProfileSwitcherSheet: View {
    @EnvironmentObject private var profiles: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @State private var pinFor: Profile?

    var body: some View {
        VStack(spacing: 22) {
            Text("Wie kijkt er?")
                .font(.title3.weight(.bold))
                .padding(.top, 22)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(profiles.profiles) { p in
                        Button {
                            if p.hasPin && p.id != profiles.activeID {
                                Haptics.tap()
                                pinFor = p
                                return
                            }
                            Haptics.press()
                            ClickSound.play()
                            withAnimation(.easeInOut) { profiles.select(p) }
                            dismiss()
                        } label: {
                            VStack(spacing: 8) {
                                ProfileAvatar(profile: p, size: 70)
                                    .overlay {
                                        if p.id == profiles.activeID {
                                            RoundedRectangle(cornerRadius: 70 * 0.18, style: .continuous)
                                                .strokeBorder(Color.white, lineWidth: 3)
                                        }
                                    }
                                Text(p.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(p.id == profiles.activeID ? Color.white : Color.secondary)
                                    .lineLimit(1)
                                    .frame(width: 80)
                            }
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal, 24)
            }

            VStack(spacing: 10) {
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        withAnimation(kronixSpring) { profiles.showPicker = true }
                    }
                } label: {
                    Label("Profielen beheren", systemImage: "person.2.fill")
                }
                .buttonStyle(SecondaryButtonStyle())

                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { profiles.showSettings = true }
                } label: {
                    Label("Instellingen", systemImage: "gearshape.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $pinFor) { p in
            PinEntryView(profile: p) { ok in
                pinFor = nil
                guard ok else { return }
                ClickSound.play()
                withAnimation(.easeInOut) { profiles.select(p) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { dismiss() }
            }
        }
    }
}

struct ProgressLine: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(Theme.gradient).frame(width: geo.size.width * max(0, min(1, value)))
            }
        }
        .frame(height: 4)
    }
}

struct PosterCard: View {
    let title: String
    let imageURL: String?
    var progress: Double?
    var downloaded = false
    var caption: String?
    /// Netflix toont geen titels onder posters; aan te zetten in Instellingen.
    @AppStorage("posterTitles") private var showTitles = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(RemoteImage(url: imageURL, fallbackText: title, maxPixel: 420))
                .overlay(alignment: .bottom) {
                    if let p = progress, p > 0.01 {
                        ProgressLine(value: p).padding(6)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if downloaded {
                        Image(systemName: "arrow.down.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Theme.accent)
                            .font(.title3)
                            .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.45), radius: 6, y: 3)

            if showTitles {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                    .foregroundStyle(.primary)
            }
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

struct CategoryChips: View {
    static let favorites = "★ Favorieten"

    let options: [String]
    @Binding var selected: String?
    @Namespace private var chipSpace

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    chip("Alles", id: "__all__", isSelected: selected == nil) { selected = nil }
                    ForEach(options, id: \.self) { option in
                        chip(option, id: option, isSelected: selected == option) { selected = option }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .onChange(of: selected) { value in
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(value ?? "__all__", anchor: .center) }
            }
        }
        .frame(height: 52)
    }

    private func chip(_ title: String, id: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { action() }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Theme.gradient)
                            .matchedGeometryEffect(id: "chip", in: chipSpace)
                    } else {
                        Capsule().fill(Theme.card)
                    }
                }
                .foregroundStyle(.white)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .id(id)
    }
}

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.weight(.bold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 48))
                .foregroundStyle(Theme.gradient)
            Text(title).font(.title3.weight(.bold))
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Rustige laadweergave in plaats van een lege pagina terwijl de playlist wordt ingelezen.
struct LibraryLoadingView: View {
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 18) {
            KronixMonogram()
                .frame(width: 70, height: 70)
                .scaleEffect(pulse ? 1.06 : 0.94)
                .opacity(pulse ? 1 : 0.7)
            Text("Playlist laden…")
                .font(.headline)
            Text("Dit gebeurt alleen de eerste keer; daarna start de app direct.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

/// Klein, niet-blokkerend label bovenin tijdens bijwerken op de achtergrond.
struct ProcessingBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(.white)
            Text("Playlist bijwerken…").font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
    }
}

struct LoadingOverlay: View {
    let message: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.white)
                Text(message).font(.subheadline.weight(.semibold))
            }
            .padding(28)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Knoppen om een playlist toe te voegen (URL of bestand); gebruikt in de lege staat en in Instellingen.
struct PlaylistImportButtons: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var showAddURL = false
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 12) {
            Button {
                showAddURL = true
            } label: {
                Label("Playlist-URL toevoegen", systemImage: "link")
            }
            .buttonStyle(PrimaryButtonStyle())

            Button {
                showImporter = true
            } label: {
                Label("M3U-bestand importeren", systemImage: "doc.badge.plus")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .sheet(isPresented: $showAddURL) { AddPlaylistSheet() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: PlaylistImportButtons.types) { result in
            if case .success(let url) = result { library.importFile(url) }
        }
    }

    static var types: [UTType] {
        var list: [UTType] = [.m3uPlaylist, .plainText, .data]
        if let m3u8 = UTType(filenameExtension: "m3u8") { list.insert(m3u8, at: 1) }
        return list
    }
}

struct NoPlaylistView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 40)
                Image(systemName: "play.rectangle.on.rectangle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Theme.gradient)
                Text("Welkom bij Kronix IPTV")
                    .font(.title.weight(.bold))
                Text("Voeg je M3U-playlist toe via een URL of importeer een bestand. Live TV, films en series worden daarna automatisch ingedeeld.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                PlaylistImportButtons()
                    .padding(.top, 8)
            }
            .padding(24)
        }
    }
}

struct AddPlaylistSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Naam (optioneel)", text: $name)
                    TextField("https://…/get.php?…", text: $url, axis: .vertical)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1...4)
                } header: {
                    Text("Playlist")
                } footer: {
                    Text("Plak hier de M3U-link van je provider. De playlist wordt op je telefoon opgeslagen en je kunt hem later verversen.")
                }
            }
            .navigationTitle("Playlist toevoegen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuleren") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("Toevoegen") {
                            busy = true
                            library.addPlaylist(name: name, urlString: url) { ok in
                                busy = false
                                if ok {
                                    Haptics.success()
                                    dismiss()
                                }
                            }
                        }
                        .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct DownloadControl: View {
    let entry: MediaEntry
    var compact = false
    @EnvironmentObject private var downloads: DownloadManager
    @State private var confirmDelete = false

    var body: some View {
        let item = downloads.item(for: entry)
        Group {
            if compact {
                compactView(item)
            } else {
                fullView(item)
            }
        }
        .confirmationDialog("Download verwijderen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Verwijderen", role: .destructive) { downloads.remove(entry) }
        } message: {
            Text("De aflevering of film is daarna alleen nog online te bekijken.")
        }
    }

    @ViewBuilder
    private func compactView(_ item: DownloadItem?) -> some View {
        if let item {
            switch item.state {
            case .downloading:
                Button { downloads.pause(entry) } label: {
                    ProgressRing(value: item.progress)
                        .overlay(Image(systemName: "pause.fill").font(.system(size: 9, weight: .bold)))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            case .paused:
                Button { downloads.resume(entry) } label: {
                    ProgressRing(value: item.progress)
                        .overlay(Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold)))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            case .completed:
                Button {
                    Haptics.tap()
                    confirmDelete = true
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Theme.accent2)
                }
                .buttonStyle(.plain)
            case .failed:
                Button { downloads.start(entry) } label: {
                    Image(systemName: "exclamationmark.arrow.circlepath")
                        .font(.title2)
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
        } else {
            Button {
                Haptics.press()
                downloads.start(entry)
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func fullView(_ item: DownloadItem?) -> some View {
        if let item {
            switch item.state {
            case .downloading:
                Button { downloads.pause(entry) } label: {
                    Label("Downloaden \(Int(item.progress * 100))% – pauzeren", systemImage: "pause.circle")
                }
                .buttonStyle(SecondaryButtonStyle())
            case .paused:
                Button { downloads.resume(entry) } label: {
                    Label("Hervatten (\(Int(item.progress * 100))%)", systemImage: "arrow.down.circle")
                }
                .buttonStyle(SecondaryButtonStyle())
            case .completed:
                Button {
                    Haptics.tap()
                    confirmDelete = true
                } label: {
                    Label("Gedownload – offline beschikbaar", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            case .failed:
                Button { downloads.start(entry) } label: {
                    Label("Download mislukt – opnieuw proberen", systemImage: "exclamationmark.arrow.circlepath")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        } else {
            Button {
                Haptics.press()
                downloads.start(entry)
            } label: {
                Label("Downloaden", systemImage: "arrow.down.circle")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }
}

struct ProgressRing: View {
    let value: Double

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.02, min(1, value)))
                .stroke(Theme.accent2, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

extension Int64 {
    var fileSizeText: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}


// MARK: - Trailer

/// Opent de trailer op YouTube (app of Safari) via een zoekopdracht op de titel.
struct TrailerButton: View {
    let title: String

    static func open(_ title: String) {
        let clean = Library.withoutYear(title)
        let year = SortInfo.year(title).map { " \($0)" } ?? ""
        let q = (clean + year + " trailer").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let app = URL(string: "youtube://results?search_query=" + q), UIApplication.shared.canOpenURL(app) {
            UIApplication.shared.open(app)
        } else if let web = URL(string: "https://m.youtube.com/results?search_query=" + q) {
            UIApplication.shared.open(web)
        }
    }

    var body: some View {
        Button {
            Haptics.tap()
            TrailerButton.open(title)
        } label: {
            Label("Trailer bekijken", systemImage: "play.rectangle")
        }
        .buttonStyle(SecondaryButtonStyle())
    }
}
