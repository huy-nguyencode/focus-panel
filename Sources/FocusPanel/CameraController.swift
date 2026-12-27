import AppKit
import AVFoundation
import SwiftUI

// Only a preview layer consumes the session: no photo, movie, audio or network output.
private final class MirrorWorker: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "local.personal.mirror", qos: .userInitiated)
    private let lock = NSLock()
    private var wanted = false

    private var active: Bool {
        lock.lock(); defer { lock.unlock() }; return wanted
    }

    func setActive(_ active: Bool, completion: @escaping (Bool, String?) -> Void) {
        lock.lock(); wanted = active; lock.unlock()
        queue.async { [self] in
            guard self.active else { stop(); completion(false, nil); return }
            do {
                if session.inputs.isEmpty {
                    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                        ?? AVCaptureDevice.default(for: .video) else {
                        completion(false, "No camera is available."); return
                    }
                    let input = try AVCaptureDeviceInput(device: device)
                    session.beginConfiguration()
                    if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
                    guard session.canAddInput(input) else {
                        session.commitConfiguration()
                        completion(false, "The camera couldn't be opened."); return
                    }
                    session.addInput(input)
                    session.commitConfiguration()
                }
                guard self.active else { stop(); completion(false, nil); return }
                if !session.isRunning { session.startRunning() }
                guard self.active else { stop(); completion(false, nil); return }
                completion(session.isRunning, session.isRunning ? nil : "The camera is unavailable. It may be in use.")
            } catch {
                stop()
                completion(false, "The camera couldn't be opened. Try again.")
            }
        }
    }

    private func stop() {
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        for input in session.inputs { session.removeInput(input) }
        session.commitConfiguration()
    }
}

@MainActor
final class CameraController: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    private var worker: MirrorWorker?
    var session: AVCaptureSession? { worker?.session }
    private var visible = false
    private var revision = 0
    private var sleepObservers: [NSObjectProtocol] = []

    init() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            sleepObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.setVisible(false) }
            })
        }
    }

    deinit {
        worker?.setActive(false) { _, _ in }
        for token in sleepObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        revision += 1
        let revision = self.revision
        if !visible {
            running = false; loading = false
            worker?.setActive(false) { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self, self.revision == revision else { return }
                    // Release the session and its internal buffers after shutdown.
                    self.worker = nil
                }
            }
            return
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            running = false
            message = AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
                ? "A quick mirror before you go." : "Allow camera access in System Settings → Privacy & Security → Camera."
            return
        }
        loading = true; message = nil
        let worker = self.worker ?? MirrorWorker()
        self.worker = worker
        worker.setActive(true) { [weak self] running, message in
            DispatchQueue.main.async {
                guard let self, self.visible, self.revision == revision else { return }
                self.loading = false; self.running = running; self.message = message
            }
        }
    }

    func connect() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            loading = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loading = false
                    if self.visible { self.setVisible(true) }
                }
            }
        } else if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            setVisible(true)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.open(url)
        }
    }
}

private final class MirrorPreviewView: NSView {
    let preview = AVCaptureVideoPreviewLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        layer?.addSublayer(preview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        preview.frame = bounds
        CATransaction.commit()
    }
}

private struct MirrorPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> MirrorPreviewView {
        let view = MirrorPreviewView(frame: .zero)
        view.preview.session = session
        if let connection = view.preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        return view
    }
    func updateNSView(_ view: MirrorPreviewView, context: Context) {
        if let connection = view.preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }
    static func dismantleNSView(_ view: MirrorPreviewView, coordinator: ()) { view.preview.session = nil }
}

private typealias CameraViewState<Value> = SwiftUI.State<Value>

struct CameraPane: View {
    @ObservedObject var camera: CameraController
    @CameraViewState private var ringLight = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let accent = IslandPalette.cameraAccent
    private let warmLight = Color(red: 1.0, green: 0.96, blue: 0.88)

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.04))
                if camera.running, let session = camera.session {
                    MirrorPreview(session: session)
                        .accessibilityLabel("Mirrored camera preview")
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "camera").font(.system(size: 25, weight: .regular)).foregroundStyle(accent)
                            .shadow(color: accent.opacity(0.35), radius: 8)
                        if camera.loading { ProgressView().controlSize(.small) }
                        else {
                            Text(camera.message ?? "Your quick mirror")
                                .font(IslandType.body).foregroundStyle(IslandPalette.secondary).multilineTextAlignment(.center).lineSpacing(3)
                            Button("Open camera") { camera.connect() }
                                .font(IslandType.action).foregroundStyle(accent)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(accent.opacity(0.14), in: Capsule())
                                .overlay(Capsule().strokeBorder(accent.opacity(0.28), lineWidth: 0.6))
                        }
                    }.padding(16)
                }
            }
            .frame(height: 186)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                if camera.running && ringLight {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(warmLight, lineWidth: 10)
                        .shadow(color: warmLight.opacity(0.85), radius: 10)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                } else {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(.white.opacity(0.08), lineWidth: 0.6)
                        .allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: ringLight)
            HStack(spacing: 6) {
                Circle().fill(camera.running ? IslandPalette.successMint : IslandPalette.secondary).frame(width: 5, height: 5)
                    .shadow(color: camera.running ? IslandPalette.successMint.opacity(0.6) : .clear, radius: 3)
                Text(camera.running ? "Mirror · Camera on" : "Camera off").font(IslandType.caption).foregroundStyle(IslandPalette.secondary)
                Spacer()
                if camera.running {
                    Button {
                        ringLight.toggle()
                        IslandHaptics.perform()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: ringLight ? "sun.max.fill" : "sun.max")
                                .font(.system(size: 11))
                            Text("Ring light")
                                .font(IslandType.time)
                        }
                        .foregroundStyle(ringLight ? IslandPalette.focusGlow : IslandPalette.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(ringLight ? IslandPalette.focusGlow.opacity(0.16) : .white.opacity(0.04), in: Capsule())
                    }.help(ringLight ? "Turn off ring light" : "Turn on warm ring light")
                    Button("Turn off") { ringLight = false; camera.setVisible(false) }
                        .font(IslandType.action).foregroundStyle(accent)
                }
            }.frame(height: 16)
        }.frame(height: 210)
    }
}
