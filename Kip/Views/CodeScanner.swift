#if os(iOS)
import AVFoundation
import KipKit
import SwiftUI
import UIKit
import VisionKit

extension View {
    /// Scan Code: Kip's own camera for the QR code your Mac shows, so you never leave for the
    /// Camera app. `found` gets the pairing link once the scanner has closed, ready for Settings
    /// to confirm. Put it on a view that stays on screen (the Settings form), never on a row.
    func codeScanner(isPresented: Binding<Bool>, found: @escaping (PairingLink) -> Void) -> some View {
        modifier(CodeScannerPresenter(isPresented: isPresented, found: found))
    }

    /// The same camera for the code that lets this device allow commands on a Mac (kip#226).
    /// Such a code counts only when it's scanned here, never as a link from somewhere else.
    func commandCodeScanner(isPresented: Binding<Bool>, found: @escaping (CommandLink) -> Void) -> some View {
        sheet(isPresented: isPresented) {
            CodeScannerView(found: { _ in }, foundCommands: found)
        }
    }
}

private struct CodeScannerPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let found: (PairingLink) -> Void
    /// Held until the scanner has gone, so what comes next (Settings) can show.
    @State private var link: PairingLink?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: handOver) {
            CodeScannerView(found: { link = $0 })
        }
    }

    private func handOver() {
        guard let link else { return }
        self.link = nil
        found(link)
    }
}

/// The scanner itself: the camera, with a line of help under it, and plain answers when the
/// camera can't be used.
struct CodeScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let found: (PairingLink) -> Void
    /// Set when the camera is open for a Mac's commands code; pairing codes don't count then.
    var foundCommands: ((CommandLink) -> Void)?

    @State private var access = CameraAccess.current
    /// A code that isn't the one we want, shown for a moment under the camera.
    @State private var problem: ScannedCode?
    /// The last code that wasn't the right one, so it's pointed out once, not every frame.
    @State private var lastWrongCode: String?
    @State private var done = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Scan Code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .task {
            if access == .notDetermined { access = await CameraAccess.request() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings, where the camera may have been allowed.
            if phase == .active { access = CameraAccess.current }
        }
        .task(id: problem) {
            guard problem != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            problem = nil
        }
    }

    @ViewBuilder
    private var content: some View {
        switch access {
        case .allowed:
            ZStack(alignment: .bottom) {
                camera.ignoresSafeArea(edges: .bottom)
                help
            }
        case .notDetermined:
            Color.clear
        case .denied:
            ContentUnavailableView {
                Label("Kip Can't Use the Camera", systemImage: "camera")
            } description: {
                Text("To scan the code on your Mac, allow Kip to use the camera in Settings. You can also copy the link on your Mac and paste it in Kip.")
            } actions: {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.borderedProminent)
            }
        case .restricted:
            ContentUnavailableView {
                Label("Camera Not Allowed", systemImage: "camera")
            } description: {
                Text("This device doesn't allow apps to use the camera. Copy the link on your Mac and paste it in Kip instead.")
            }
        case .noCamera:
            ContentUnavailableView {
                Label("No Camera", systemImage: "camera")
            } description: {
                Text("This device has no camera. Copy the link on your Mac and paste it in Kip instead.")
            }
        }
    }

    @ViewBuilder
    private var camera: some View {
        Group {
            // Live Text's scanner where the device has it; the plain camera on older iPads.
            if DataScannerViewController.isSupported {
                LiveCodeScanner(read: read)
            } else {
                PlainCodeScanner(read: read)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Camera")
        .accessibilityHint("Point this device at the code in Kip's Settings on your Mac. Kip reads it by itself.")
    }

    private var help: some View {
        Text(Self.help(for: problem, commands: foundCommands != nil))
            .font(.callout)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 360)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
            .animation(.default, value: problem)
    }

    private static func help(for problem: ScannedCode?, commands: Bool) -> String {
        if commands {
            return problem == nil
                ? String(localized: "On the Mac, open Kip's Settings and choose Allow from iPhone or iPad under Commands on This Mac. Then point this device at the code.")
                : String(localized: "That's another code. On the Mac, choose Allow from iPhone or iPad under Commands on This Mac.")
        }
        switch problem {
        case .commands:
            return String(localized: "That code is for allowing commands. To pair, choose Pair iPhone or iPad on your Mac.")
        case .notForKip:
            return String(localized: "That code isn't from Kip. Use the code in Kip's Settings on your Mac.")
        case .onlyOnThatMac:
            return String(localized: "That code only works on your Mac. Sign in with Tailscale in Kip on your Mac and on this device, then show the code again.")
        case .pairing, nil:
            return String(localized: "On your Mac, open Kip's Settings and choose Pair iPhone or iPad. Then point this device at the code.")
        }
    }

    private func read(_ payload: String) {
        guard !done, payload != lastWrongCode else { return }
        let code = ScannedCode(payload)
        if let foundCommands, case .commands(let link) = code {
            finish()
            foundCommands(link)
            dismiss()
            return
        }
        guard foundCommands == nil, let link = code.link else {
            lastWrongCode = payload
            problem = code
            UIAccessibility.post(notification: .announcement, argument: Self.help(for: code, commands: foundCommands != nil))
            return
        }
        finish()
        found(link)
        dismiss()
    }

    private func finish() {
        done = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Found your Mac's code."))
    }
}

/// Whether Kip may use the camera.
enum CameraAccess: Equatable {
    case notDetermined, allowed, denied, restricted, noCamera

    static var current: CameraAccess {
        guard AVCaptureDevice.default(for: .video) != nil else { return .noCamera }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .allowed
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    /// Asks once (the system's own prompt, with Kip's NSCameraUsageDescription).
    static func request() async -> CameraAccess {
        _ = await AVCaptureDevice.requestAccess(for: .video)
        return current
    }
}

/// VisionKit's scanner: it highlights the code it sees, guides you closer, and lets you pinch
/// to zoom, the way Live Text does in the Camera.
private struct LiveCodeScanner: UIViewControllerRepresentable {
    let read: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.read = read
        guard !scanner.isScanning else { return }
        do {
            try scanner.startScanning()
        } catch {
            // Not on screen yet: start once it is.
            DispatchQueue.main.async { try? scanner.startScanning() }
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(read: read) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var read: (String) -> Void

        init(read: @escaping (String) -> Void) {
            self.read = read
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            addedItems.forEach(take)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            take(item)
        }

        private func take(_ item: RecognizedItem) {
            if case .barcode(let code) = item, let text = code.payloadStringValue {
                read(text)
            }
        }
    }
}

/// The camera with AVFoundation's QR reader, for iPads too old for VisionKit's scanner.
private struct PlainCodeScanner: UIViewControllerRepresentable {
    let read: (String) -> Void

    func makeUIViewController(context: Context) -> PlainCodeScannerController {
        let controller = PlainCodeScannerController()
        controller.read = read
        return controller
    }

    func updateUIViewController(_ controller: PlainCodeScannerController, context: Context) {
        controller.read = read
    }
}

final class PlainCodeScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var read: ((String) -> Void)?

    private let session = AVCaptureSession()
    /// Starting and stopping the camera blocks, so it happens off the main thread.
    private let queue = DispatchQueue(label: "com.toddw.Kip.code-scanner")
    private var preview: AVCaptureVideoPreviewLayer?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input)
        else { return }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        self.preview = preview

        // Keeps the picture upright as the iPad turns.
        let rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
        self.rotation = rotation
        Self.turn(preview, to: rotation.videoRotationAngleForHorizonLevelPreview)
        rotationObservation = rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: .new) { [weak preview] _, change in
            guard let angle = change.newValue else { return }
            DispatchQueue.main.async { if let preview { Self.turn(preview, to: angle) } }
        }
    }

    nonisolated private static func turn(_ preview: AVCaptureVideoPreviewLayer, to angle: CGFloat) {
        guard let connection = preview.connection, connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let session = session
        queue.async { if !session.isRunning { session.startRunning() } }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    // Called on the main queue (setMetadataObjectsDelegate above).
    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let texts = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        MainActor.assumeIsolated {
            texts.forEach { read?($0) }
        }
    }
}
#endif
