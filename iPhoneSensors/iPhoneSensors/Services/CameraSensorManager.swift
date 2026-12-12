import Foundation
import AVFoundation
import Combine

@MainActor
class CameraSensorManager: ObservableObject {
    @Published var isFrontCameraAvailable = false
    @Published var isRearCameraAvailable = false
    @Published var isFlashAvailable = false
    @Published var isTorchAvailable = false
    @Published var torchLevel: Float = 0
    @Published var maxZoomFactor: CGFloat = 1
    @Published var cameraAccessGranted = false
    @Published var microphoneAccessGranted = false

    private var isStarted = false

    @Published var audioSessionCategory: String = ""
    @Published var audioSampleRate: Double = 0
    @Published var audioInputChannels: Int = 0
    @Published var isAudioInputAvailable = false

    /// Stream of sensor samples for the logging pipeline.
    let samplePublisher = PassthroughSubject<SensorSample, Never>()

    func startUpdates() {
        guard !isStarted else {
            appLog("[Camera] ⚠ Already started")
            return
        }
        isStarted = true
        appLog("[Camera] ── Starting Camera Sensors ──")

        isFrontCameraAvailable = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil
        isRearCameraAvailable = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil

        appLog("[Camera] Front camera: \(isFrontCameraAvailable)")
        appLog("[Camera] Rear camera: \(isRearCameraAvailable)")

        if let backCamera = AVCaptureDevice.default(for: .video) {
            isFlashAvailable = backCamera.hasFlash
            isTorchAvailable = backCamera.hasTorch
            torchLevel = backCamera.torchLevel
            maxZoomFactor = backCamera.activeFormat.videoMaxZoomFactor
            appLog("[Camera] Flash: \(isFlashAvailable), Torch: \(isTorchAvailable)")
            appLog("[Camera] Max zoom: \(maxZoomFactor)x")
        } else {
            appLog("[Camera] ⚠ No back camera device found")
        }

        checkCameraAccess()
        checkMicrophoneAccess()
        updateAudioInfo()

        let hasUltraWide = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
        let hasTelephoto = AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back) != nil
        let hasLiDAR = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) != nil
        samplePublisher.send(SensorSample(
            sensorID: .camera,
            payload: .cameraSnapshot(CameraPayload(
                hasFront: isFrontCameraAvailable,
                hasBack: isRearCameraAvailable,
                hasUltraWide: hasUltraWide,
                hasTelephoto: hasTelephoto,
                hasLiDAR: hasLiDAR,
                zoom: Double(maxZoomFactor)))))

        appLog("[Camera] ✅ Camera sensors initialization complete")
    }

    func stopUpdates() {
        guard isStarted else { return }
        isStarted = false
        appLog("[Camera] ■ Stopping camera sensors")
    }

    func checkCameraAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAccessGranted = true
            appLog("[Camera] ✓ Camera access: Authorized")
        case .notDetermined:
            cameraAccessGranted = false
            appLog("[Camera] ? Camera access: Not Determined — will request in welcome flow")
        case .denied:
            cameraAccessGranted = false
            appLog("[Camera] ❌ Camera access: Denied")
        case .restricted:
            cameraAccessGranted = false
            appLog("[Camera] ⚠ Camera access: Restricted")
        @unknown default:
            cameraAccessGranted = false
            appLog("[Camera] ⚠ Camera access: Unknown status")
        }
    }

    func checkMicrophoneAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            microphoneAccessGranted = true
            appLog("[Camera] ✓ Microphone access: Authorized")
        case .notDetermined:
            microphoneAccessGranted = false
            appLog("[Camera] ? Microphone access: Not Determined — will request in welcome flow")
        case .denied:
            microphoneAccessGranted = false
            appLog("[Camera] ❌ Microphone access: Denied")
        case .restricted:
            microphoneAccessGranted = false
            appLog("[Camera] ⚠ Microphone access: Restricted")
        @unknown default:
            microphoneAccessGranted = false
        }
    }

    func requestCameraAccess() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            Task { @MainActor in
                self?.cameraAccessGranted = granted
                appLog("[Camera] \(granted ? "✓" : "❌") Camera access: \(granted ? "Granted" : "Denied")")
            }
        }
    }

    func requestMicrophoneAccess() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor in
                self?.microphoneAccessGranted = granted
                appLog("[Camera] \(granted ? "✓" : "❌") Microphone access: \(granted ? "Granted" : "Denied")")
            }
        }
    }

    private func updateAudioInfo() {
        let session = AVAudioSession.sharedInstance()
        audioSessionCategory = session.category.rawValue
        isAudioInputAvailable = session.isInputAvailable
        audioSampleRate = session.sampleRate
        audioInputChannels = session.inputNumberOfChannels
        appLog("[Camera] Audio category: \(audioSessionCategory)")
        appLog("[Camera] Sample rate: \(audioSampleRate) Hz")
        appLog("[Camera] Input channels: \(audioInputChannels)")
    }

    func setTorch(level: Float) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else {
            appLog("[Camera] ❌ Cannot set torch")
            return
        }
        guard level.isFinite, (0...1).contains(level) else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if level > 0 {
                try device.setTorchModeOn(level: level)
            } else {
                device.torchMode = .off
            }
            torchLevel = device.torchLevel
        } catch {
            appLog("Torch update failed: \(error.localizedDescription)")
            return
        }
        appLog("[Camera] 🔦 Torch: \(level)")
    }
}
