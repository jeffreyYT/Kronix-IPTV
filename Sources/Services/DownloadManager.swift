import Foundation
import UIKit
import CryptoKit
import UserNotifications

enum DownloadState: String, Codable {
    case downloading, paused, completed, failed
}

struct DownloadItem: Identifiable, Codable, Equatable {
    var id: String { entry.url }
    var entry: MediaEntry
    var state: DownloadState
    var progress: Double
    var bytesWritten: Int64
    var bytesExpected: Int64
    var fileName: String?
    var errorText: String?
    var addedAt: Date

    init(entry: MediaEntry) {
        self.entry = entry
        state = .downloading
        progress = 0
        bytesWritten = 0
        bytesExpected = 0
        fileName = nil
        errorText = nil
        addedAt = Date()
    }
}

final class DownloadIndex: ObservableObject {
    @Published var completed: Set<String> = []
    @Published var activeCount = 0
    @Published var totalBytes: Int64 = 0
    @Published var hasItems = false

    func isDownloaded(_ entry: MediaEntry) -> Bool { completed.contains(entry.url) }
}

/// Downloads lopen via een achtergrond-URLSession: ze gaan door als het scherm uit staat
/// of de app op de achtergrond staat. iOS beheert de overdracht zelf.
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()
    static let sessionID = "nl.kronixhosting.iptv.downloads"

    @Published private(set) var items: [DownloadItem] = [] {
        didSet { syncIndex() }
    }
    /// Lichtgewicht lijst van voltooide downloads, zodat overzichten niet bij elke voortgangsupdate hertekenen.
    let index = DownloadIndex()
    var backgroundCompletionHandler: (() -> Void)?

    private var session: URLSession!
    private let folder: URL
    private let resumeFolder: URL
    private let stateURL: URL
    private var pausing = Set<String>()
    private var lastProgress: [String: Date] = [:] // alleen op de delegate-queue
    private var askedNotifications = false

    override init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = docs.appendingPathComponent("Downloads", isDirectory: true)
        resumeFolder = support.appendingPathComponent("ResumeData", isDirectory: true)
        stateURL = support.appendingPathComponent("downloads.json")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.createDirectory(at: resumeFolder, withIntermediateDirectories: true)
        super.init()

        if let data = try? Data(contentsOf: stateURL),
           let saved = try? JSONDecoder().decode([DownloadItem].self, from: data) {
            items = saved
        }
        syncIndex()

        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 60 * 60 * 24 * 7
        config.httpAdditionalHeaders = ["User-Agent": LibraryStore.userAgent]
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        reconcile()
    }

    private func syncIndex() {
        let done = Set(items.filter { $0.state == .completed }.map { $0.id })
        if done != index.completed { index.completed = done }
        let active = items.filter { $0.state == .downloading }.count
        if active != index.activeCount { index.activeCount = active }
        let bytes = items.filter { $0.state == .completed }.reduce(Int64(0)) { $0 + max($1.bytesWritten, $1.bytesExpected) }
        if bytes != index.totalBytes { index.totalBytes = bytes }
        if index.hasItems != !items.isEmpty { index.hasItems = !items.isEmpty }
    }

    // MARK: - Opvragen

    func item(for entry: MediaEntry) -> DownloadItem? {
        items.first { $0.id == entry.url }
    }

    func localURL(for entry: MediaEntry) -> URL? {
        guard let item = item(for: entry), item.state == .completed, let name = item.fileName else { return nil }
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var activeItems: [DownloadItem] { items.filter { $0.state != .completed } }
    var completedItems: [DownloadItem] { items.filter { $0.state == .completed } }

    var totalBytesOnDisk: Int64 {
        completedItems.reduce(0) { $0 + max($1.bytesWritten, $1.bytesExpected) }
    }

    // MARK: - Acties

    func start(_ entry: MediaEntry) {
        guard entry.kind != .live, let url = URL(string: entry.url) else { return }
        if let existing = item(for: entry), existing.state == .downloading || existing.state == .completed { return }
        requestNotificationPermission()
        pausing.remove(entry.url)

        var download = self.item(for: entry) ?? DownloadItem(entry: entry)
        download.state = .downloading
        download.errorText = nil

        let task: URLSessionDownloadTask
        if let data = loadResumeData(for: entry.url) {
            task = session.downloadTask(withResumeData: data)
            deleteResumeData(for: entry.url)
        } else {
            var request = URLRequest(url: url)
            request.setValue(LibraryStore.userAgent, forHTTPHeaderField: "User-Agent")
            task = session.downloadTask(with: request)
        }
        task.taskDescription = entry.url
        upsert(download)
        task.resume()
        save()
    }

    func startAll(_ entries: [MediaEntry]) {
        entries.forEach { start($0) }
    }

    func pause(_ entry: MediaEntry) {
        Haptics.tap()
        let id = entry.url
        pausing.insert(id)
        update(id) { $0.state = .paused }
        save()
        session.getAllTasks { tasks in
            guard let task = tasks.first(where: { $0.taskDescription == id }) as? URLSessionDownloadTask else { return }
            task.cancel(byProducingResumeData: { data in
                DispatchQueue.main.async {
                    if let data { self.storeResumeData(data, for: id) }
                }
            })
        }
    }

    func resume(_ entry: MediaEntry) { start(entry) }

    func remove(_ entry: MediaEntry) {
        Haptics.warning()
        let id = entry.url
        session.getAllTasks { tasks in
            tasks.filter { $0.taskDescription == id }.forEach { $0.cancel() }
        }
        if let name = item(for: entry)?.fileName {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        deleteResumeData(for: id)
        items.removeAll { $0.id == id }
        save()
    }

    func removeAll() {
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        for item in items {
            if let name = item.fileName { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            deleteResumeData(for: item.id)
        }
        items = []
        save()
    }

    // MARK: - Intern

    private func reconcile() {
        session.getAllTasks { tasks in
            let running = Set(tasks.compactMap { $0.taskDescription })
            DispatchQueue.main.async {
                var changed = false
                for i in self.items.indices where self.items[i].state == .downloading && !running.contains(self.items[i].id) {
                    let hasResume = self.loadResumeData(for: self.items[i].id) != nil
                    self.items[i].state = hasResume ? .paused : .failed
                    self.items[i].errorText = hasResume ? nil : "Onderbroken"
                    changed = true
                }
                if changed { self.save() }
            }
        }
    }

    private func upsert(_ item: DownloadItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item } else { items.insert(item, at: 0) }
    }

    private func update(_ id: String, _ change: (inout DownloadItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }

    private func save() {
        let snapshot = items
        let url = stateURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
    }

    static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func resumeURL(for id: String) -> URL {
        resumeFolder.appendingPathComponent(Self.hash(id) + ".resume")
    }

    private func storeResumeData(_ data: Data, for id: String) {
        try? data.write(to: resumeURL(for: id), options: .atomic)
    }

    private func loadResumeData(for id: String) -> Data? {
        try? Data(contentsOf: resumeURL(for: id))
    }

    private func deleteResumeData(for id: String) {
        try? FileManager.default.removeItem(at: resumeURL(for: id))
    }

    private func requestNotificationPermission() {
        guard !askedNotifications else { return }
        askedNotifications = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyFinished(_ item: DownloadItem) {
        let content = UNMutableNotificationContent()
        content.title = "Download voltooid"
        if item.entry.kind == .episode {
            content.body = "\(item.entry.playerTitle) \(item.entry.episodeCode) staat klaar om offline te kijken."
        } else {
            content.body = "\(item.entry.name) staat klaar om offline te kijken."
        }
        content.sound = .default
        let request = UNNotificationRequest(identifier: item.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        let now = Date()
        if let last = lastProgress[id], now.timeIntervalSince(last) < 0.5 { return }
        lastProgress[id] = now
        let fraction = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        DispatchQueue.main.async {
            guard !self.pausing.contains(id) else { return }
            self.update(id) {
                $0.state = .downloading
                $0.progress = fraction
                $0.bytesWritten = totalBytesWritten
                $0.bytesExpected = totalBytesExpectedToWrite
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }

        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            DispatchQueue.main.async {
                self.update(id) {
                    $0.state = .failed
                    $0.errorText = "Server gaf foutcode \(http.statusCode)"
                }
                self.save()
            }
            return
        }

        var ext = URL(string: id)?.pathExtension.lowercased() ?? ""
        if ext.isEmpty || ext.count > 5 || ext == "php" {
            ext = ((downloadTask.response?.suggestedFilename ?? "") as NSString).pathExtension.lowercased()
        }
        if ext.isEmpty || ext.count > 5 { ext = "mp4" }

        let name = Self.hash(id) + "." + ext
        var dest = folder.appendingPathComponent(name)
        let fm = FileManager.default
        try? fm.removeItem(at: dest)
        do {
            try fm.moveItem(at: location, to: dest)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dest.setResourceValues(values)
            let size = ((try? fm.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber)?.int64Value ?? 0
            DispatchQueue.main.async {
                self.update(id) {
                    $0.state = .completed
                    $0.progress = 1
                    $0.fileName = name
                    $0.bytesWritten = size
                    $0.bytesExpected = size
                    $0.errorText = nil
                }
                self.save()
                if UIApplication.shared.applicationState == .active { Haptics.success() }
                if let item = self.items.first(where: { $0.id == id }) { self.notifyFinished(item) }
            }
        } catch {
            DispatchQueue.main.async {
                self.update(id) {
                    $0.state = .failed
                    $0.errorText = "Opslaan mislukt"
                }
                self.save()
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription else { return }
        let nsError = error as NSError
        let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        DispatchQueue.main.async {
            if let resumeData { self.storeResumeData(resumeData, for: id) }
            if self.pausing.remove(id) != nil {
                self.update(id) { $0.state = .paused }
            } else if nsError.code == NSURLErrorCancelled && resumeData == nil {
                // Verwijderd door gebruiker
            } else {
                self.update(id) {
                    $0.state = resumeData != nil ? .paused : .failed
                    $0.errorText = resumeData != nil ? "Verbinding verbroken – tik om te hervatten" : error.localizedDescription
                }
            }
            self.save()
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.backgroundCompletionHandler?()
            self.backgroundCompletionHandler = nil
        }
    }
}
