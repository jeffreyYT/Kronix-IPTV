import SwiftUI
import AVFoundation

@main
struct KronixIPTVApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    // Bewust geen @StateObject: zo hertekent de hele app niet bij elke kleine wijziging.
    private let library: LibraryStore
    private let userData: UserDataStore
    private let profiles: ProfileStore
    private let downloads = DownloadManager.shared
    private let playback = PlaybackCoordinator()

    init() {
        let ud = UserDataStore()
        userData = ud
        let p = ProfileStore(userData: ud)
        let lib = LibraryStore()
        lib.setFilter(hideAdult: ud.hideAdult, kids: p.active?.isKids == true)
        p.onProfileChanged = { [weak lib, weak ud, weak p] in
            guard let lib, let ud else { return }
            lib.setFilter(hideAdult: ud.hideAdult, kids: p?.active?.isKids == true)
        }
        profiles = p
        library = lib
        SyncManager.shared.configure(library: lib, userData: ud, profiles: p)

        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        try? AVAudioSession.sharedInstance().setActive(true)

        let tab = UITabBarAppearance()
        tab.configureWithTransparentBackground()
        tab.backgroundEffect = UIBlurEffect(style: .systemChromeMaterialDark)
        tab.backgroundColor = UIColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 0.75)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundEffect = UIBlurEffect(style: .systemChromeMaterialDark)
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(userData)
                .environmentObject(profiles)
                .environmentObject(downloads)
                .environmentObject(downloads.index)
                .environmentObject(playback)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onAppear {
                    playback.configure(library: library, userData: userData, downloads: downloads)
                    library.loadActive()
                    SyncManager.shared.startAutoSync()
                }
                .onOpenURL { url in library.importFile(url) }
                .onChange(of: scenePhase) { phase in
                    switch phase {
                    case .active: SyncManager.shared.syncSoon(delay: 1)
                    case .background: SyncManager.shared.syncInBackground()
                    default: break
                    }
                }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if UIDevice.current.userInterfaceIdiom == .pad { OrientationLock.current = .all }
        _ = DownloadManager.shared
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.current
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        DownloadManager.shared.backgroundCompletionHandler = completionHandler
    }
}

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var downloadIndex: DownloadIndex
    @StateObject private var router = AppRouter()
    private var showSplash: Bool { profiles.playIntro }

    var body: some View {
        ZStack {
            TabView(selection: $router.tab) {
                HomeView()
                    .tabItem { Label("Home", systemImage: "house.fill") }
                    .tag(0)
                LiveTVView()
                    .tabItem { Label("Live TV", systemImage: "dot.radiowaves.left.and.right") }
                    .tag(1)
                MoviesView()
                    .tabItem { Label("Films", systemImage: "film.fill") }
                    .tag(2)
                SeriesListView()
                    .tabItem { Label("Series", systemImage: "play.tv.fill") }
                    .tag(3)
                DownloadsView()
                    .tabItem { Label("Downloads", systemImage: "arrow.down.circle.fill") }
                    .badge(downloadIndex.activeCount)
                    .tag(4)
            }
            .id(profiles.activeID)
            .transition(.opacity)
            .onChange(of: router.tab) { _ in UISelectionFeedbackGenerator().selectionChanged() }

            PlayerOverlay()

            if profiles.showPicker {
                ProfilePickerView()
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .scale(scale: 1.08))))
                    .zIndex(10)
            }

            if library.isProcessing && !library.library.isEmpty && !showSplash {
                VStack {
                    ProcessingBanner()
                        .padding(.top, 6)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
                .zIndex(9)
            }

            if library.isLoading && !showSplash && !profiles.showPicker {
                LoadingOverlay(message: library.loadingMessage)
                    .transition(.opacity)
                    .zIndex(11)
            }

            if showSplash {
                SplashView { profiles.playIntro = false }
                    .zIndex(20)
            }
        }
        .environmentObject(router)
        .onAppear { DemoMode.apply(library: library, profiles: profiles, router: router) }
        .animation(.easeInOut(duration: 0.25), value: library.isLoading)
        .animation(.easeInOut(duration: 0.3), value: library.isProcessing)
        .sheet(isPresented: $profiles.showSettings) { SettingsView() }
        .alert("Er ging iets mis",
               isPresented: Binding(get: { library.errorMessage != nil },
                                    set: { if !$0 { library.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.errorMessage ?? "")
        }
    }
}


/// Alleen voor de screenshot-workflow op GitHub: start met `-kxDemoURL <url> -kxTab <n>`.
/// Gewone gebruikers merken hier niets van.
enum DemoMode {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "kxDemoURL") != nil }

    static func apply(library: LibraryStore, profiles: ProfileStore, router: AppRouter) {
        let d = UserDefaults.standard
        guard let url = d.string(forKey: "kxDemoURL") else { return }
        profiles.launchPick = false
        profiles.playIntro = false
        profiles.showPicker = false
        router.tab = d.integer(forKey: "kxTab")
        if !library.playlists.contains(where: { $0.sourceURL == url }) {
            library.addPlaylist(name: "Demo", urlString: url) { _ in }
        }
    }
}
