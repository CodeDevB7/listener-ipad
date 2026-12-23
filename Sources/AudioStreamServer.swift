import Foundation
import Network
import AVFoundation
import Combine
import UIKit

enum EQPreset: String, CaseIterable, Identifiable {
    case flat = "Flat"
    case bassBoost = "Bass Boost"
    case vocal = "Vocal"
    case warm = "Warm"
    case treble = "Treble"

    var id: String { rawValue }

    var gains: [Float] {
        switch self {
        case .flat:      return [0, 0, 0, 0, 0]
        case .bassBoost: return [7, 4, 0, 1, 2]
        case .vocal:     return [-2, 1, 5, 4, 1]
        case .warm:      return [4, 3, 1, -1, -2]
        case .treble:    return [0, 0, 1, 4, 6]
        }
    }
}

enum StreamCodec: String {
    case pcm = "PCM Lossless"
    case adpcm = "ADPCM 4:1"
}

final class AudioStreamServer: ObservableObject {
    @Published var isListening: Bool = false
    @Published var isConnected: Bool = false
    @Published var statusText: String = LocalizationManager.shared.t("status_starting")
    @Published var clientAddress: String = "-"
    @Published var ipAddress: String = LocalizationManager.shared.t("ip_searching")
    @Published var deviceName: String = UIDevice.current.name
    @Published var activeCodec: StreamCodec = .pcm
    @Published var audioLevel: Float = 0.0
    @Published var spectrumBars: [Float] = Array(repeating: 0.06, count: 16)

    // Real iPadOS Control Center system volume
    @Published var volume: Float = AVAudioSession.sharedInstance().outputVolume
    @Published var isMuted: Bool = false {
        didSet {
            engineLock.lock()
            engine.mainMixerNode.outputVolume = isMuted ? 0.0 : 1.0
            engineLock.unlock()
        }
    }

    // External Mic Mode (OFF by default to preserve pure .playback music quality)
    @Published var micEnabled: Bool = false
    @Published var micClientConnected: Bool = false
    @Published var micLevel: Float = 0.0
    @Published var micStatusText: String = LocalizationManager.shared.t("mic_off_status")

    @Published var selectedPreset: EQPreset = .flat
    @Published var eqGains: [Float] = [0, 0, 0, 0, 0]

    let audioPort: UInt16
    let controlPort: UInt16
    let micPort: UInt16
    let eqFrequencies: [Float] = [60, 230, 910, 3600, 12000]

    private let sampleRate: Double = 48000.0
    private let channels: AVAudioChannelCount = 2
    private let framesPerBuffer: AVAudioFrameCount = 1024
    private var pcmChunkBytes: Int { Int(framesPerBuffer) * Int(channels) * MemoryLayout<Int16>.size }
    private var adpcmChunkBytes: Int { Int(framesPerBuffer) }

    // Audio engine & synchronization (fresh engine per mode avoids RemoteIO <-> VoiceProcessingIO crashes)
    private var engine = AVAudioEngine()
    private var playerNode = AVAudioPlayerNode()
    private var eqNode = AVAudioUnitEQ(numberOfBands: 5)
    private let engineLock = NSLock()
    private var isReconfiguringEngine: Bool = false
    private var audioFormat: AVAudioFormat!
    private var micTargetFormat: AVAudioFormat!
    private var micTapInstalled: Bool = false
    private var voiceProcessingActive: Bool = false
    private var micConverter: AVAudioConverter?
    private var micConverterInputFormat: AVAudioFormat?
    private var engineConfigObserver: NSObjectProtocol?

    // Network listeners & connections
    private var audioListener: NWListener?
    private var controlListener: NWListener?
    private var micListener: NWListener?
    private var activeConnection: NWConnection?
    private var activeMicConnection: NWConnection?
    private var pathMonitor: NWPathMonitor?

    private let networkQueue = DispatchQueue(label: "com.local.listener.network", qos: .userInteractive)
    private let controlQueue = DispatchQueue(label: "com.local.listener.control", qos: .utility)
    private let micQueue = DispatchQueue(label: "com.local.listener.mic", qos: .userInteractive)
    private let monitorQueue = DispatchQueue(label: "com.local.listener.pathmonitor", qos: .utility)

    // Speaker receive state (accessed strictly on networkQueue)
    private var receiveBuffer = Data()
    private var headerChecked: Bool = false
    private var streamIsAdpcm: Bool = false
    private let adpcmDecoder = StereoIMAAdpcmDecoder()
    private var pendingBuffers: Int = 0
    private var playbackGeneration: UInt64 = 0
    private let maxPendingBuffers: Int = 8

    // Mic backpressure state (accessed strictly on micQueue)
    private var inFlightMicSends: Int = 0
    private let maxInFlightMicSends: Int = 4

    // UI update throttling (~24 FPS max to keep A8X/iPad Air 2 cool & smooth)
    private var lastSpectrumUIUpdate: CFAbsoluteTime = 0
    private var lastMicUIUpdate: CFAbsoluteTime = 0
    private let uiMinInterval: CFAbsoluteTime = 0.042

    private let bandCoeffs: [Float]
    private var observers: [NSObjectProtocol] = []

    init(audioPort: UInt16 = 50005, controlPort: UInt16 = 50006, micPort: UInt16 = 50007) {
        self.audioPort = audioPort
        self.controlPort = controlPort
        self.micPort = micPort

        let visFreqs: [Double] = [
            60, 90, 130, 190, 280, 400, 600, 900,
            1300, 1900, 2700, 3800, 5400, 7600, 10500, 14500
        ]
        self.bandCoeffs = visFreqs.map { f in
            Float(2.0 * cos(2.0 * Double.pi * f / 48000.0))
        }

        self.audioFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        )!

        self.micTargetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 48000.0,
            channels: 1,
            interleaved: true
        )!

        setupAudioSession(forMic: false)
        setupAudioEngine()
        setupAudioNotifications()
        startNetworkPathMonitor()
        refreshIPAddress()

        self.volume = SystemVolumeController.shared.currentSystemVolume
        SystemVolumeController.shared.onSystemVolumeChanged = { [weak self] newVol in
            self?.volume = newVol
        }
    }

    deinit {
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()
        if let cfgObs = engineConfigObserver {
            NotificationCenter.default.removeObserver(cfgObs)
            engineConfigObserver = nil
        }
        pathMonitor?.cancel()
        stop()
    }

    // MARK: - Network Path Monitor & IP Discovery

    private func startNetworkPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            self?.refreshIPAddress()
        }
        monitor.start(queue: monitorQueue)
        self.pathMonitor = monitor
    }

    func refreshLocalizedStatuses() {
        DispatchQueue.main.async {
            if self.isConnected {
                self.statusText = LocalizationManager.shared.t("status_connected")
            } else if self.isListening {
                self.statusText = LocalizationManager.shared.t("status_standby")
            } else {
                self.statusText = LocalizationManager.shared.t("status_stopped")
            }
            if !self.micEnabled {
                self.micStatusText = LocalizationManager.shared.t("mic_off_status")
            } else if self.micClientConnected {
                self.micStatusText = self.voiceProcessingActive
                    ? LocalizationManager.shared.t("mic_connected_aec")
                    : LocalizationManager.shared.t("mic_connected_std")
            } else {
                self.micStatusText = self.voiceProcessingActive
                    ? LocalizationManager.shared.t("mic_active_aec")
                    : LocalizationManager.shared.t("mic_active_std")
            }
            self.refreshIPAddress()
        }
    }

    func refreshIPAddress() {
        let ip = Self.getWiFiIPAddress() ?? LocalizationManager.shared.t("ip_no_wifi")
        DispatchQueue.main.async {
            self.ipAddress = ip
        }
    }

    // MARK: - System Volume & EQ Controls

    func setSystemVolume(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        self.volume = clamped
        SystemVolumeController.shared.setSystemVolume(clamped)
    }

    func adjustSystemVolume(by delta: Float) {
        setSystemVolume(SystemVolumeController.shared.currentSystemVolume + delta)
    }

    func applyPreset(_ preset: EQPreset) {
        selectedPreset = preset
        let gains = preset.gains
        eqGains = gains
        engineLock.lock()
        for i in 0..<min(eqNode.bands.count, gains.count) {
            eqNode.bands[i].gain = gains[i]
        }
        engineLock.unlock()
    }

    func setBandGain(index: Int, gain: Float) {
        guard index >= 0 && index < eqNode.bands.count else { return }
        let clamped = max(-12.0, min(12.0, gain))
        eqGains[index] = clamped
        engineLock.lock()
        eqNode.bands[index].gain = clamped
        engineLock.unlock()
    }

    // MARK: - Audio Interruption & Configuration Recovery

    private func setupAudioNotifications() {
        let nc = NotificationCenter.default

        let interObs = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            self?.handleAudioInterruption(note)
        }

        let routeObs = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            self?.handleRouteChange(note)
        }

        observers = [interObs, routeObs]
        attachEngineConfigObserver()
    }

    private func attachEngineConfigObserver() {
        if let old = engineConfigObserver {
            NotificationCenter.default.removeObserver(old)
        }
        engineConfigObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            if !self.isReconfiguringEngine {
                self.reconfigureAudioPipeline(forMic: self.micEnabled)
            }
        }
    }

    private func handleAudioInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }

        if type == .ended {
            reconfigureAudioPipeline(forMic: micEnabled)
        }
    }

    private func handleRouteChange(_ notification: Notification) {
        guard let info = notification.userInfo,
              let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal) else { return }

        if reason == .oldDeviceUnavailable || reason == .newDeviceAvailable {
            if !isReconfiguringEngine {
                reconfigureAudioPipeline(forMic: micEnabled)
            }
        }
    }

    // MARK: - External Mic Toggle (Hardware Echo & Noise Cancellation)

    func setMicEnabled(_ enabled: Bool) {
        DispatchQueue.main.async {
            if enabled == self.micEnabled { return }
            if enabled {
                AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        if granted {
                            self.enableMicPipeline()
                        } else {
                            self.micEnabled = false
                            self.micStatusText = LocalizationManager.shared.t("mic_denied")
                        }
                    }
                }
            } else {
                self.disableMicPipeline()
            }
        }
    }

    private func enableMicPipeline() {
        reconfigureAudioPipeline(forMic: true)
        startMicListener()
        micEnabled = true
        if voiceProcessingActive {
            micStatusText = LocalizationManager.shared.t("mic_active_aec")
        } else {
            micStatusText = LocalizationManager.shared.t("mic_active_std")
        }
    }

    private func disableMicPipeline() {
        stopMicListener()
        reconfigureAudioPipeline(forMic: false)
        micEnabled = false
        micClientConnected = false
        micLevel = 0.0
        micStatusText = LocalizationManager.shared.t("mic_off_status")
    }

    /// Safely tears down the old engine, activates AVAudioSession FIRST, builds a fresh AVAudioEngine
    /// (playback graph attached BEFORE VoiceProcessingIO), and installs a format-safe mic tap.
    private func reconfigureAudioPipeline(forMic: Bool) {
        engineLock.lock()
        isReconfiguringEngine = true

        // 1. Tear down previous engine safely (disable VP before stop to avoid AURemoteIO teardown crash)
        if micTapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            micTapInstalled = false
        }
        playerNode.stop()
        if voiceProcessingActive {
            if #available(iOS 13.0, *) {
                try? engine.inputNode.setVoiceProcessingEnabled(false)
            }
            voiceProcessingActive = false
        }
        engine.stop()
        micConverter = nil
        micConverterInputFormat = nil

        // Advance playback generation on networkQueue so stale completion callbacks are ignored
        networkQueue.async { [weak self] in
            guard let self = self else { return }
            self.playbackGeneration &+= 1
            self.pendingBuffers = 0
        }

        // 2. Activate AVAudioSession FIRST (.playAndRecord + .voiceChat BEFORE touching inputNode!)
        setupAudioSession(forMic: forMic)

        // 3. Create a brand-new AVAudioEngine + nodes so CoreAudio never retains stale RemoteIO/VPIO format state
        let newEngine = AVAudioEngine()
        let newPlayer = AVAudioPlayerNode()
        let newEQ = AVAudioUnitEQ(numberOfBands: 5)
        for i in 0..<newEQ.bands.count {
            let band = newEQ.bands[i]
            band.filterType = .parametric
            band.frequency = eqFrequencies[i]
            band.bandwidth = 1.0
            band.gain = i < eqGains.count ? eqGains[i] : 0.0
            band.bypass = false
        }

        // 4. Attach & connect playback graph BEFORE enabling VoiceProcessingIO (required for hardware AEC)
        newEngine.attach(newPlayer)
        newEngine.attach(newEQ)
        newEngine.connect(newPlayer, to: newEQ, format: audioFormat)
        newEngine.connect(newEQ, to: newEngine.mainMixerNode, format: audioFormat)
        newEngine.connect(newEngine.mainMixerNode, to: newEngine.outputNode, format: nil)
        newEngine.mainMixerNode.outputVolume = isMuted ? 0.0 : 1.0

        // 5. Enable hardware VoiceProcessingIO (AEC + Noise Suppression) ONLY when forMic == true
        var vpOk = false
        if forMic {
            if #available(iOS 13.0, *) {
                do {
                    try newEngine.inputNode.setVoiceProcessingEnabled(true)
                    vpOk = true
                } catch {
                    vpOk = false
                }
            }
            // Use format: nil so CoreAudio supplies the exact native VPIO/hardware tap format (zero NSException risk)
            newEngine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                self?.handleMicAudioBuffer(buffer)
            }
            micTapInstalled = true
        }

        engine = newEngine
        playerNode = newPlayer
        eqNode = newEQ
        voiceProcessingActive = vpOk

        engine.prepare()
        do {
            try engine.start()
            playerNode.play()
        } catch {
            updateStatus("Audio engine error: \(error.localizedDescription)")
        }

        isReconfiguringEngine = false
        engineLock.unlock()

        DispatchQueue.main.async { [weak self] in
            self?.attachEngineConfigObserver()
        }
    }

    private func handleMicAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        let srcFormat = buffer.format
        guard srcFormat.sampleRate > 0, srcFormat.channelCount > 0, buffer.frameLength > 0 else { return }

        // Lazily create or recreate AVAudioConverter if the hardware/VPIO format changes
        if micConverter == nil || micConverterInputFormat != srcFormat {
            micConverter = AVAudioConverter(from: srcFormat, to: micTargetFormat)
            micConverterInputFormat = srcFormat
        }
        guard let converter = micConverter else { return }

        let ratio = 48000.0 / srcFormat.sampleRate
        let outFrames = max(AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64, 256)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: micTargetFormat, frameCapacity: outFrames) else { return }

        var error: NSError?
        var consumed = false
        let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        if status == .error || error != nil {
            converter.reset()
            return
        }

        let frames = Int(outBuffer.frameLength)
        guard frames > 0, let int16Ptr = outBuffer.int16ChannelData?[0] else { return }

        // Throttle UI mic level meter to ~24 FPS
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastMicUIUpdate >= uiMinInterval {
            lastMicUIUpdate = now
            var peak: Int32 = 0
            for i in 0..<frames {
                let v = abs(Int32(int16Ptr[i]))
                if v > peak { peak = v }
            }
            let level = min(1.0, Float(peak) / 24000.0)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.micLevel = self.micLevel * 0.4 + level * 0.6
            }
        }

        let byteCount = frames * MemoryLayout<Int16>.size
        let data = Data(bytes: int16Ptr, count: byteCount)

        micQueue.async { [weak self] in
            guard let self = self, let conn = self.activeMicConnection else { return }
            if self.inFlightMicSends >= self.maxInFlightMicSends {
                return
            }
            self.inFlightMicSends += 1
            conn.send(content: data, completion: .contentProcessed { [weak self] _ in
                self?.micQueue.async {
                    guard let self = self else { return }
                    self.inFlightMicSends = max(0, self.inFlightMicSends - 1)
                }
            })
        }
    }

    private func startMicListener() {
        micQueue.async { [weak self] in
            guard let self = self, self.micListener == nil else { return }
            do {
                let tcpOptions = NWProtocolTCP.Options()
                tcpOptions.noDelay = true
                let params = NWParameters(tls: nil, tcp: tcpOptions)
                params.allowLocalEndpointReuse = true
                guard let nwPort = NWEndpoint.Port(rawValue: self.micPort) else { return }
                let listener = try NWListener(using: params, on: nwPort)
                listener.newConnectionHandler = { [weak self] conn in
                    self?.handleNewMicConnection(conn)
                }
                listener.start(queue: self.micQueue)
                self.micListener = listener
            } catch {
                DispatchQueue.main.async {
                    self.micStatusText = "Mic port error: \(error.localizedDescription)"
                }
            }
        }
    }

    private func stopMicListener() {
        micQueue.async { [weak self] in
            guard let self = self else { return }
            self.activeMicConnection?.cancel()
            self.activeMicConnection = nil
            self.micListener?.cancel()
            self.micListener = nil
            self.inFlightMicSends = 0
        }
    }

    private func handleNewMicConnection(_ conn: NWConnection) {
        activeMicConnection?.cancel()
        activeMicConnection = conn
        inFlightMicSends = 0

        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                DispatchQueue.main.async {
                    self.micClientConnected = true
                    self.micStatusText = self.voiceProcessingActive
                        ? LocalizationManager.shared.t("mic_connected_aec")
                        : LocalizationManager.shared.t("mic_connected_std")
                }
            case .failed, .cancelled:
                if self.activeMicConnection === conn {
                    self.activeMicConnection = nil
                    self.inFlightMicSends = 0
                    DispatchQueue.main.async {
                        self.micClientConnected = false
                        if self.micEnabled {
                            self.micStatusText = LocalizationManager.shared.t("mic_standby")
                        }
                    }
                }
            default:
                break
            }
        }
        conn.start(queue: micQueue)
    }

    // MARK: - Audio Session & Engine Setup

    private func setupAudioSession(forMic: Bool) {
        do {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: [])
            if forMic {
                // Use .defaultToSpeaker so audio stays on iPad speakers while VoiceProcessingIO handles AEC
                try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker])
            } else {
                // Pure high-quality stereo playback mode when mic is OFF
                try session.setCategory(.playback, mode: .default, options: [])
            }
            try session.setPreferredSampleRate(sampleRate)
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
        } catch {
            updateStatus("Audio session error: \(error.localizedDescription)")
        }
    }

    private func setupAudioEngine() {
        engineLock.lock()
        for i in 0..<eqNode.bands.count {
            let band = eqNode.bands[i]
            band.filterType = .parametric
            band.frequency = eqFrequencies[i]
            band.bandwidth = 1.0
            band.gain = eqGains[i]
            band.bypass = false
        }

        engine.attach(playerNode)
        engine.attach(eqNode)
        engine.connect(playerNode, to: eqNode, format: audioFormat)
        engine.connect(eqNode, to: engine.mainMixerNode, format: audioFormat)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        engine.mainMixerNode.outputVolume = isMuted ? 0.0 : 1.0
        engine.prepare()
        do {
            try engine.start()
            playerNode.play()
        } catch {
            updateStatus("Audio engine error: \(error.localizedDescription)")
        }
        engineLock.unlock()
    }

    private func ensureEngineRunning() {
        engineLock.lock()
        defer { engineLock.unlock() }
        if isReconfiguringEngine { return }
        if !engine.isRunning {
            do {
                engine.prepare()
                try engine.start()
            } catch {
                updateStatus("Audio engine error: \(error.localizedDescription)")
                return
            }
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    // MARK: - Server Lifecycle

    func start() {
        startAudioListener()
        startControlListener()
    }

    func stop() {
        stopMicListener()

        networkQueue.async { [weak self] in
            guard let self = self else { return }
            self.activeConnection?.cancel()
            self.activeConnection = nil
            self.audioListener?.cancel()
            self.audioListener = nil
            self.receiveBuffer.removeAll(keepingCapacity: false)
            self.playbackGeneration &+= 1
            self.pendingBuffers = 0
        }

        controlQueue.async { [weak self] in
            self?.controlListener?.cancel()
            self?.controlListener = nil
        }

        engineLock.lock()
        if micTapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            micTapInstalled = false
        }
        playerNode.stop()
        engine.stop()
        engineLock.unlock()

        DispatchQueue.main.async {
            self.isListening = false
            self.isConnected = false
            self.micEnabled = false
            self.micClientConnected = false
            self.clientAddress = "-"
            self.audioLevel = 0.0
            self.micLevel = 0.0
            self.spectrumBars = Array(repeating: 0.06, count: 16)
            self.statusText = LocalizationManager.shared.t("status_stopped")
        }
    }

    // MARK: - Audio Stream TCP Server (Port 50005)

    private func startAudioListener() {
        networkQueue.async { [weak self] in
            guard let self = self, self.audioListener == nil else { return }
            self.refreshIPAddress()
            self.ensureEngineRunning()

            do {
                let tcpOptions = NWProtocolTCP.Options()
                tcpOptions.noDelay = true
                let params = NWParameters(tls: nil, tcp: tcpOptions)
                params.allowLocalEndpointReuse = true

                guard let nwPort = NWEndpoint.Port(rawValue: self.audioPort) else { return }
                let newListener = try NWListener(using: params, on: nwPort)

                newListener.service = NWListener.Service(
                    name: UIDevice.current.name,
                    type: "_listenerspeaker._tcp"
                )

                newListener.stateUpdateHandler = { [weak self] state in
                    guard let self = self else { return }
                    switch state {
                    case .ready:
                        DispatchQueue.main.async {
                            self.isListening = true
                            if !self.isConnected {
                                self.statusText = LocalizationManager.shared.t("status_standby")
                            }
                        }
                    case .failed(let error):
                        DispatchQueue.main.async {
                            self.isListening = false
                            self.statusText = "Server error: \(error.localizedDescription)"
                        }
                        self.restartAudioListenerAfterDelay()
                    case .cancelled:
                        DispatchQueue.main.async {
                            self.isListening = false
                        }
                    default:
                        break
                    }
                }

                newListener.newConnectionHandler = { [weak self] connection in
                    self?.handleNewAudioConnection(connection)
                }

                newListener.start(queue: self.networkQueue)
                self.audioListener = newListener
            } catch {
                self.updateStatus("Gagal buka port \(self.audioPort): \(error.localizedDescription)")
            }
        }
    }

    private func restartAudioListenerAfterDelay() {
        networkQueue.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            self.audioListener?.cancel()
            self.audioListener = nil
            self.startAudioListener()
        }
    }

    private func handleNewAudioConnection(_ connection: NWConnection) {
        activeConnection?.cancel()
        activeConnection = connection
        receiveBuffer.removeAll(keepingCapacity: true)
        headerChecked = false
        streamIsAdpcm = false
        adpcmDecoder.reset()
        playbackGeneration &+= 1
        pendingBuffers = 0

        let endpointDescription = "\(connection.endpoint)"
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.ensureEngineRunning()
                DispatchQueue.main.async {
                    self.isConnected = true
                    self.clientAddress = endpointDescription
                    self.activeCodec = .pcm
                    self.statusText = LocalizationManager.shared.t("status_connected")
                }
                self.receiveNextAudioChunk(from: connection)
            case .failed, .cancelled:
                if self.activeConnection === connection {
                    self.activeConnection = nil
                    self.receiveBuffer.removeAll(keepingCapacity: true)
                    DispatchQueue.main.async {
                        self.isConnected = false
                        self.clientAddress = "-"
                        self.audioLevel = 0.0
                        self.spectrumBars = Array(repeating: 0.06, count: 16)
                        self.statusText = LocalizationManager.shared.t("status_standby")
                    }
                }
            default:
                break
            }
        }
        connection.start(queue: networkQueue)
    }

    private func receiveNextAudioChunk(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }

            if let data = data, !data.isEmpty {
                self.receiveBuffer.append(data)
                self.processBufferedAudio()
            }

            if isComplete || error != nil {
                connection.cancel()
                return
            }

            self.receiveNextAudioChunk(from: connection)
        }
    }

    private func processBufferedAudio() {
        if !headerChecked {
            guard receiveBuffer.count >= 4 else { return }
            let magic = String(data: receiveBuffer.prefix(4), encoding: .ascii) ?? ""
            if magic == "ADP1" {
                receiveBuffer.removeFirst(4)
                streamIsAdpcm = true
                DispatchQueue.main.async { self.activeCodec = .adpcm }
            } else if magic == "PCM1" {
                receiveBuffer.removeFirst(4)
                streamIsAdpcm = false
                DispatchQueue.main.async { self.activeCodec = .pcm }
            } else {
                streamIsAdpcm = false
                DispatchQueue.main.async { self.activeCodec = .pcm }
            }
            headerChecked = true
        }

        let chunkSize = streamIsAdpcm ? adpcmChunkBytes : pcmChunkBytes
        while receiveBuffer.count >= chunkSize {
            let chunk = Data(receiveBuffer.prefix(chunkSize))
            receiveBuffer.removeFirst(chunkSize)

            if pendingBuffers >= maxPendingBuffers {
                if streamIsAdpcm {
                    _ = adpcmDecoder.decode(chunk)
                }
                continue
            }

            if streamIsAdpcm {
                let decoded = adpcmDecoder.decode(chunk)
                scheduleInt16Samples(decoded)
            } else {
                schedulePCMData(chunk)
            }
        }
    }

    private func schedulePCMData(_ chunk: Data) {
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: framesPerBuffer),
              let floatChannels = pcmBuffer.floatChannelData else { return }

        pcmBuffer.frameLength = framesPerBuffer
        let leftCh = floatChannels[0]
        let rightCh = floatChannels[1]
        let frameCount = Int(framesPerBuffer)
        var peak: Float = 0.0

        chunk.withUnsafeBytes { rawBuffer in
            guard let ptr = rawBuffer.bindMemory(to: Int16.self).baseAddress else { return }
            let scale: Float = 1.0 / 32768.0
            for i in 0..<frameCount {
                let l = Float(ptr[i * 2]) * scale
                let r = Float(ptr[i * 2 + 1]) * scale
                leftCh[i] = l
                rightCh[i] = r
                let mag = max(abs(l), abs(r))
                if mag > peak { peak = mag }
            }
        }

        enqueueAndVisualize(pcmBuffer: pcmBuffer, monoRef: leftCh, frameCount: frameCount, peak: peak)
    }

    private func scheduleInt16Samples(_ samples: [Int16]) {
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: framesPerBuffer),
              let floatChannels = pcmBuffer.floatChannelData else { return }

        let frameCount = min(Int(framesPerBuffer), samples.count / 2)
        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)
        let leftCh = floatChannels[0]
        let rightCh = floatChannels[1]
        let scale: Float = 1.0 / 32768.0
        var peak: Float = 0.0

        for i in 0..<frameCount {
            let l = Float(samples[i * 2]) * scale
            let r = Float(samples[i * 2 + 1]) * scale
            leftCh[i] = l
            rightCh[i] = r
            let mag = max(abs(l), abs(r))
            if mag > peak { peak = mag }
        }

        enqueueAndVisualize(pcmBuffer: pcmBuffer, monoRef: leftCh, frameCount: frameCount, peak: peak)
    }

    private func enqueueAndVisualize(pcmBuffer: AVAudioPCMBuffer, monoRef: UnsafeMutablePointer<Float>, frameCount: Int, peak: Float) {
        let now = CFAbsoluteTimeGetCurrent()
        let shouldUpdateUI = (now - lastSpectrumUIUpdate) >= uiMinInterval
        var bars: [Float]? = nil

        if shouldUpdateUI {
            lastSpectrumUIUpdate = now
            let n = min(256, frameCount)
            var computed = [Float](repeating: 0.06, count: 16)
            for b in 0..<16 {
                let coeff = bandCoeffs[b]
                var s0: Float = 0
                var s1: Float = 0
                var s2: Float = 0
                for i in 0..<n {
                    s0 = monoRef[i] + coeff * s1 - s2
                    s2 = s1
                    s1 = s0
                }
                let power = max(0, s1 * s1 + s2 * s2 - coeff * s1 * s2)
                let mag = sqrt(power) / Float(n)
                computed[b] = min(1.0, max(0.06, mag * 6.5))
            }
            bars = computed
        }

        let gen = playbackGeneration
        var scheduled = false

        engineLock.lock()
        if !isReconfiguringEngine && engine.isRunning {
            if !playerNode.isPlaying {
                playerNode.play()
            }
            pendingBuffers += 1
            scheduled = true
            playerNode.scheduleBuffer(pcmBuffer) { [weak self] in
                self?.networkQueue.async {
                    guard let self = self, self.playbackGeneration == gen else { return }
                    self.pendingBuffers = max(0, self.pendingBuffers - 1)
                }
            }
        }
        engineLock.unlock()

        if scheduled, let computedBars = bars {
            DispatchQueue.main.async {
                self.audioLevel = min(1.0, peak * 1.4)
                for i in 0..<16 {
                    self.spectrumBars[i] = self.spectrumBars[i] * 0.45 + computedBars[i] * 0.55
                }
            }
        }
    }

    // MARK: - Remote Control HTTP Server (Port 50006)

    private func startControlListener() {
        controlQueue.async { [weak self] in
            guard let self = self, self.controlListener == nil else { return }
            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                guard let nwPort = NWEndpoint.Port(rawValue: self.controlPort) else { return }
                let listener = try NWListener(using: params, on: nwPort)
                listener.newConnectionHandler = { [weak self] conn in
                    self?.handleControlConnection(conn)
                }
                listener.start(queue: self.controlQueue)
                self.controlListener = listener
            } catch {
            }
        }
    }

    private func handleControlConnection(_ conn: NWConnection) {
        conn.start(queue: controlQueue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, _, _ in
            guard let self = self,
                  let data = data,
                  let request = String(data: data, encoding: .utf8) else {
                conn.cancel()
                return
            }

            let firstLine = request.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.components(separatedBy: " ")
            let target = parts.count >= 2 ? parts[1] : "/status"

            if target.hasPrefix("/set"), let comps = URLComponents(string: "http://localhost" + target) {
                let items = comps.queryItems ?? []
                DispatchQueue.main.async {
                    for item in items {
                        switch item.name {
                        case "volume":
                            if let v = Float(item.value ?? "") {
                                self.setSystemVolume(v)
                            }
                        case "delta":
                            if let d = Float(item.value ?? "") {
                                self.adjustSystemVolume(by: d)
                            }
                        case "muted":
                            self.isMuted = (item.value == "1" || item.value == "true")
                        case "mic":
                            let wantMic = (item.value == "1" || item.value == "true")
                            self.setMicEnabled(wantMic)
                        case "preset":
                            if let raw = item.value,
                               let p = EQPreset.allCases.first(where: { $0.rawValue.lowercased() == raw.lowercased() }) {
                                self.applyPreset(p)
                            }
                        default:
                            break
                        }
                    }
                    self.sendControlResponse(conn)
                }
            } else {
                DispatchQueue.main.async {
                    self.sendControlResponse(conn)
                }
            }
        }
    }

    private func sendControlResponse(_ conn: NWConnection) {
        let payload: [String: Any] = [
            "name": deviceName,
            "volume": Double(String(format: "%.2f", volume)) ?? 1.0,
            "muted": isMuted,
            "micEnabled": micEnabled,
            "micConnected": micClientConnected,
            "preset": selectedPreset.rawValue,
            "connected": isConnected,
            "codec": activeCodec.rawValue
        ]
        let body = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        conn.send(content: response, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private func updateStatus(_ text: String) {
        DispatchQueue.main.async {
            self.statusText = text
        }
    }

    static func getWiFiIPAddress() -> String? {
        var fallbackAddress: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            let addr = ptr.pointee.ifa_addr.pointee
            if (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
               addr.sa_family == UInt8(AF_INET) {
                let name = String(cString: ptr.pointee.ifa_name)
                if name.hasPrefix("en") {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(
                        ptr.pointee.ifa_addr,
                        socklen_t(addr.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        socklen_t(0),
                        NI_NUMERICHOST
                    ) == 0 {
                        let ip = String(cString: hostname)
                        if name == "en0" {
                            return ip
                        }
                        if fallbackAddress == nil {
                            fallbackAddress = ip
                        }
                    }
                }
            }
        }
        return fallbackAddress
    }
}
