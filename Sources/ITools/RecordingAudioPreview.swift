import AVFoundation
import Combine

struct RecordingInputLevel {
    enum State { case off, disconnected, needsPermission, denied, listening, quiet, unavailable }
    var state: State
    var value: Double = 0
    private var lastSignal: TimeInterval

    init(enabled: Bool, connected: Bool, authorization: AVAuthorizationStatus, now: TimeInterval) {
        lastSignal = now
        if !enabled { state = .off }
        else if !connected { state = .disconnected }
        else if authorization == .authorized { state = .listening }
        else if authorization == .notDetermined { state = .needsPermission }
        else { state = .denied }
    }

    mutating func read(_ power: Float, now: TimeInterval) {
        value = power.isFinite ? min(1, max(0, (Double(power) + 60) / 60)) : 0
        if value > 0 { lastSignal = now }
        state = now - lastSignal >= 2 ? .quiet : .listening
    }
}

final class RecordingAudioPreview: ObservableObject {
    struct Source: Identifiable {
        let id: String
        let name: String
        init(id: String, name: String) { self.id = id; self.name = name }
        init(_ device: AVCaptureDevice) {
            id = device.uniqueID
            name = device.localizedName
        }
    }

    @Published private(set) var source: Source?
    @Published private(set) var sources: [Source] = []
    @Published private(set) var level = RecordingInputLevel(enabled: false, connected: false, authorization: .notDetermined, now: 0)
    private var generation = UUID()
    private let queue: DispatchQueue
    private var session: AVCaptureSession?
    private var timer: DispatchSourceTimer?

    init(queue: DispatchQueue) { self.queue = queue }

    func select(enabled: Bool, id: String, sources: [Source], defaultInput: Source?, authorization: AVAuthorizationStatus) {
        stop()
        self.sources = sources
        source = id.isEmpty ? defaultInput : sources.first { $0.id == id }
        level = RecordingInputLevel(enabled: enabled, connected: source != nil, authorization: authorization,
                                    now: ProcessInfo.processInfo.systemUptime)
    }

    func prepare(enabled: Bool, id: String, devices: [AVCaptureDevice]) {
        let active = devices.filter(\.isConnected)
        let defaultDevice = enabled && id.isEmpty ? AVCaptureDevice.default(for: .audio) : nil
        select(enabled: enabled, id: id, sources: active.map(Source.init), defaultInput: defaultDevice.map(Source.init),
               authorization: AVCaptureDevice.authorizationStatus(for: .audio))
        guard level.state == .listening, let source else { return }
        let token = generation
        queue.async {
            guard let device = AVCaptureDevice(uniqueID: source.id), device.isConnected else {
                self.report(token, state: .disconnected)
                return
            }
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                  let input = try? AVCaptureDeviceInput(device: device) else {
                self.report(token, state: .unavailable)
                return
            }
            let session = AVCaptureSession()
            guard session.canAddInput(input) else { self.report(token, state: .unavailable); return }
            session.addInput(input)
            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output) else { self.report(token, state: .unavailable); return }
            session.addOutput(output)
            self.session = session
            session.startRunning()
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            self.timer = timer
            timer.schedule(deadline: .now(), repeating: .milliseconds(100))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                guard device.isConnected, session.isRunning else {
                    self.report(token, state: device.isConnected ? .unavailable : .disconnected)
                    self.releaseInput()
                    return
                }
                let power = output.connection(with: .audio)?.audioChannels.map(\.averagePowerLevel).max()
                self.report(token, power: power ?? -.infinity)
            }
            timer.resume()
        }
    }

    private func report(_ token: UUID, state: RecordingInputLevel.State? = nil, power: Float = -.infinity) {
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.generation else { return }
            if let state { self.level.state = state }
            else { self.read(power, now: ProcessInfo.processInfo.systemUptime) }
        }
    }

    func read(_ power: Float, now: TimeInterval) {
        level.read(power, now: now)
    }

    func stop() {
        generation = UUID()
        // The recording session is started on this same queue, after the input is released.
        queue.async { self.releaseInput() }
    }

    private func releaseInput() {
        timer?.cancel(); timer = nil
        session?.stopRunning(); session = nil
    }
}
