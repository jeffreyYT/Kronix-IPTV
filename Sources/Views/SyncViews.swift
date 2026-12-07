import SwiftUI
import AVFoundation
import CoreImage.CIFilterBuiltins

// MARK: - Rij in Instellingen

struct SyncRowLabel: View {
    @ObservedObject private var sync = SyncManager.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: sync.enabled ? "checkmark.icloud.fill" : "icloud")
                .font(.title3)
                .foregroundStyle(sync.enabled ? Theme.accent : Color.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cloud sync")
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(sync.statusIsError ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var subtitle: String {
        guard sync.enabled else { return "Uit" }
        if !sync.statusText.isEmpty { return sync.statusText }
        guard let last = sync.lastSync else { return "Aan" }
        return "Laatst: " + last.formatted(date: .abbreviated, time: .shortened)
    }
}

// MARK: - Sync-instellingen

struct SyncSettingsView: View {
    @ObservedObject private var sync = SyncManager.shared
    @State private var serverText = SyncManager.shared.server
    @State private var codeText = ""
    @State private var showScanner = false
    @State private var busy = false
    @State private var confirmOff = false

    var body: some View {
        Form {
            if sync.enabled {
                enabledSections
            } else {
                setupSections
            }
        }
        .navigationTitle("Cloud sync")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showScanner) {
            QRScannerSheet { text in
                showScanner = false
                guard let parsed = SyncManager.parse(text) else {
                    Haptics.error()
                    return
                }
                codeText = parsed.code
                if let s = parsed.server { serverText = s }
                Haptics.success()
                connect(code: parsed.code)
            }
        }
        .confirmationDialog("Sync uitzetten op deze iPhone?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Sync uitzetten", role: .destructive) {
                sync.disable()
                Haptics.warning()
            }
        } message: {
            Text("Je gegevens blijven op deze iPhone en in de cloud staan.")
        }
    }

    // MARK: Nog niet gekoppeld

    @ViewBuilder private var setupSections: some View {
        Section {
            Button {
                Haptics.tap()
                showScanner = true
            } label: {
                Label("QR-code scannen", systemImage: "qrcode.viewfinder")
            }
            .disabled(busy)
            HStack {
                TextField("KX-XXXXX-XXXXX-XXXXX-XXXXX", text: $codeText)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button("Koppel") { connect(code: codeText) }
                    .disabled(busy || SyncManager.normalize(codeText).count < 22)
            }
        } header: {
            Text("Koppelen met een ander apparaat")
        } footer: {
            Text("Op Windows vind je de QR-code en sync-code onder Instellingen › Cloud sync.")
        }

        Section {
            Button {
                connect(code: SyncManager.newCode())
            } label: {
                Label("Nieuwe sync starten", systemImage: "plus.circle")
            }
            .disabled(busy)
        } footer: {
            Text("Maakt een nieuwe sync-code voor deze iPhone. Daarmee koppel je daarna je andere apparaten.")
        }

        serverSection

        if busy || sync.statusIsError {
            Section {
                HStack(spacing: 10) {
                    if busy { ProgressView() }
                    Text(busy ? "Verbinden…" : sync.statusText)
                        .foregroundStyle(sync.statusIsError && !busy ? Color.red : Color.secondary)
                }
            }
        }
    }

    // MARK: Gekoppeld

    @ViewBuilder private var enabledSections: some View {
        Section {
            HStack {
                Spacer()
                QRCodeView(text: sync.link)
                    .frame(width: 190, height: 190)
                    .padding(10)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Spacer()
            }
            .listRowBackground(Color.clear)
            VStack(alignment: .leading, spacing: 6) {
                Text("Sync-code").font(.caption).foregroundStyle(.secondary)
                Text(SyncManager.pretty(sync.code))
                    .font(.system(.headline, design: .monospaced))
                    .textSelection(.enabled)
            }
            Button {
                UIPasteboard.general.string = SyncManager.pretty(sync.code)
                Haptics.success()
            } label: {
                Label("Code kopiëren", systemImage: "doc.on.doc")
            }
        } header: {
            Text("Koppel een ander apparaat")
        } footer: {
            Text("Bewaar deze code goed: wie hem heeft, kan je sync-gegevens lezen. Alles wordt op je apparaat versleuteld; de server kan niets lezen.")
        }

        Section {
            Button {
                sync.sync(manual: true)
            } label: {
                HStack {
                    Label("Nu synchroniseren", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if sync.isSyncing { ProgressView() }
                }
            }
            .disabled(sync.isSyncing)
            if !sync.statusText.isEmpty {
                Text(sync.statusText)
                    .font(.footnote)
                    .foregroundStyle(sync.statusIsError ? Color.red : Color.secondary)
            }
        } header: {
            Text("Status")
        } footer: {
            Text("Synchroniseert automatisch bij het openen van de app, elke minuut en na het kijken.\nServer: \(sync.server)")
        }

        Section {
            Button("Sync uitzetten", role: .destructive) { confirmOff = true }
        }
    }

    private var serverSection: some View {
        Section {
            TextField("https://…/sync.php", text: $serverText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Sync-server")
        } footer: {
            Text("Het adres van sync.php op je eigen hosting. Bij scannen wordt dit automatisch ingevuld.")
        }
    }

    private func connect(code: String) {
        guard !busy else { return }
        busy = true
        let server = serverText.trimmingCharacters(in: .whitespacesAndNewlines)
        sync.start(newCode: code, server: server) { ok in
            busy = false
            if ok { codeText = "" }
        }
    }
}

// MARK: - QR-code tonen

struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "qrcode").resizable().scaledToFit().foregroundStyle(.black)
        }
    }

    static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - QR-code scannen

struct QRScannerSheet: View {
    let onFound: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var denied = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if denied {
                    VStack(spacing: 14) {
                        Image(systemName: "camera.fill").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Geen toegang tot de camera")
                            .font(.headline)
                        Text("Sta cameratoegang toe in Instellingen, of typ de sync-code over.")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                        Button("Open Instellingen") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(30)
                } else {
                    QRScannerRepresentable(onFound: onFound)
                        .ignoresSafeArea()
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 3)
                        .frame(width: 240, height: 240)
                    VStack {
                        Spacer()
                        Text("Richt op de QR-code in de Windows-app")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 40)
                    }
                }
            }
            .navigationTitle("QR-code scannen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annuleer") { dismiss() }
                }
            }
            .onAppear {
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .denied, .restricted: denied = true
                case .notDetermined:
                    AVCaptureDevice.requestAccess(for: .video) { ok in
                        DispatchQueue.main.async { denied = !ok }
                    }
                default: break
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct QRScannerRepresentable: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let vc = QRScannerController()
        vc.onFound = onFound
        return vc
    }

    func updateUIViewController(_ vc: QRScannerController, context: Context) {}
}

final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onFound: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var done = false
    private let queue = DispatchQueue(label: "nl.kronixhosting.iptv.qr")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        queue.async { [weak self] in self?.configure() }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.beginConfiguration()
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
        }
        session.commitConfiguration()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let layer = AVCaptureVideoPreviewLayer(session: self.session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = self.view.bounds
            self.view.layer.addSublayer(layer)
            self.preview = layer
        }
        session.startRunning()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let s = session
        queue.async { if s.isRunning { s.stopRunning() } }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !done, let value = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        done = true
        let s = session
        queue.async { s.stopRunning() }
        onFound?(value)
    }
}
