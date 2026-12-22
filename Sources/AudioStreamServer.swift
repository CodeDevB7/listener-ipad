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

    /// 5-band gains in dB: [60Hz, 230Hz, 910Hz, 3.6kHz, 12kHz]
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
    case adpcm = "ADPCM 4:1 Hemat"
}

final class AudioStreamServer: ObservableObject {
    @Published var isListening: Bool = false
    @Published var isConnected: Bool = false
    @Published var statusText: String = "Memulai..."
    @Published var clientAddress: String = "-"
    @Published var ipAddress: String = "Mencari IP..."
    @Published var deviceName: String = UIDevice.current.name
    @Published var activeCodec: StreamCodec = .pcm
    @Published var audioLevel: Float = 0.0
    @Published var spectrumBars: [Float] = Array(repeating: 0.05, count: 16)

    @Published var volume: Float = AVAudioSession.sharedInstance().outputVolume
    @Published var isMuted: Bool = false {
        didSet {
            engine.mainMixerNode.outputVolume = isMuted ? 0.0 : 1.0
        }
    }
    @Published var selectedPreset: EQPreset = .flat
    @Published var eqGains: [Float] = [0, 0, 0, 0, 0]

    let audioPort: UInt16
    let controlPort: UInt16
    let eqFrequencies: [Float] = [60, 230, 910, 3600, 12000]

    private let sampleRate: Double = 48000.0
    private let channels: AVAudioChannelCount = 2
    private let framesPerBuffer: AVAudioFrameCount = 1024
    private var pcmChunkBytes: Int { Int(framesPerBuffer) * Int(channels) * MemoryLayout<Int16>.size }
    private var adpcmChunkBytes: Int { Int(framesPerBuffer) }

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: 5)
    private var audioFormat: AVAudioFormat!

    private var audioListener: NWListener?
    private var controlListener: NWListener?
    private var activeConnection: NWConnection?
    private let networkQueue = DispatchQueue(label: "com.local.listener.network", qos: .userInteractive)
    private let controlQueue = DispatchQueue(label: "com.local.listener.control", qos: .utility)

    private var receiveBuffer = Data()
    private var headerChecked: Bool = false
    private var streamIsAdpcm: Bool = false
    private let adpcmDecoder = StereoIMAAdpcmDecoder()

    private var pendingBuffers: Int = 0
    private let maxPendingBuffers: Int = 8

    // Precomputed Goertzel coefficients for 16 logarithmically spaced visualizer bands
    private let bandCoeffs: [Float]

    init(audioPort: UInt16 = 50005, controlPort: UInt16 = 50006) {
        self.audioPort = audioPort
        self.controlPort = controlPort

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

        setupAudioSession()
        setupAudioEngine()
        refreshIPAddress()
        self.volume = SystemVolumeController.shared.currentSystemVolume
        SystemVolumeController.shared.onSystemVolumeChanged = { [weak self] newVol in
            self?.volume = newVol
        }
    }

    func setSystemVolume(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        self.volume = clamped
        SystemVolumeController.shared.setSystemVolume(clamped)
    }

    func adjustSystemVolume(by delta: Float) {
        setSystemVolume(SystemVolumeController.shared.currentSystemVolume + delta)
    }

    deinit {
        stop()
    }

    func refreshIPAddress() {
        let ip = Self.getWiFiIPAddress() ?? "Wi-Fi tidak terhubung"
        DispatchQueue.main.async {
            self.ipAddress = ip
        }
    }

    func applyPreset(_ preset: EQPreset) {
        selectedPreset = preset
        let gains = preset.gains
        eqGains = gains
        for i in 0..<min(eqNode.bands.count, gains.count) {
            eqNode.bands[i].gain = gains[i]
        }
    }

    func setBandGain(index: Int, gain: Float) {
        guard index >= 0 && index < eqNode.bands.count else { return }
        let clamped = max(-12.0, min(12.0, gain))
        eqGains[index] = clamped
        eqNode.bands[index].gain = clamped
    }

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setPreferredSampleRate(sampleRate)
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
        } catch {
            updateStatus("Audio session error: \(error.localizedDescription)")
        }
    }

    private func setupAudioEngine() {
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
        engine.mainMixerNode.outputVolume = isMuted ? 0.0 : 1.0
        startEngineIfNeeded()
    }

    private func startEngineIfNeeded() {
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                updateStatus("Audio engine error: \(error.localizedDescription)")
            }
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    func start() {
        startAudioListener()
        startControlListener()
    }

    func stop() {
        activeConnection?.cancel()
        activeConnection = nil
        audioListener?.cancel()
        audioListener = nil
        controlListener?.cancel()
        controlListener = nil
        receiveBuffer.removeAll(keepingCapacity: false)
        playerNode.stop()
        engine.stop()
        DispatchQueue.main.async {
            self.isListening = false
            self.isConnected = false
            self.clientAddress = "-"
            self.audioLevel = 0.0
            self.spectrumBars = Array(repeating: 0.05, count: 16)
            self.statusText = "Berhenti"
        }
    }

    private func startAudioListener() {
        guard audioListener == nil else { return }
        refreshIPAddress()
        startEngineIfNeeded()

        do {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.allowLocalEndpointReuse = true

            guard let nwPort = NWEndpoint.Port(rawValue: audioPort) else { return }
            let newListener = try NWListener(using: params, on: nwPort)

            // Advertise via Bonjour / mDNS for Auto-Discovery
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
                            self.statusText = "Standby — Menunggu koneksi..."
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

            newListener.start(queue: networkQueue)
            self.audioListener = newListener
        } catch {
            updateStatus("Gagal buka port \(audioPort): \(error.localizedDescription)")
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
        pendingBuffers = 0

        let endpointDescription = "\(connection.endpoint)"
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.startEngineIfNeeded()
                DispatchQueue.main.async {
                    self.isConnected = true
                    self.clientAddress = endpointDescription
                    self.activeCodec = .pcm
                    self.statusText = "Menerima audio"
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
                        self.spectrumBars = Array(repeating: 0.05, count: 16)
                        self.statusText = "Standby — Menunggu koneksi..."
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
                // Backward compatibility with raw PCM v1 senders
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
                    // Keep ADPCM predictor state in sync even if we drop audio playback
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
        // Compute 16-band spectrum via fast Goertzel on first 256 samples
        let n = min(256, frameCount)
        var bars = [Float](repeating: 0.05, count: 16)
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
            bars[b] = min(1.0, max(0.06, mag * 6.5))
        }

        pendingBuffers += 1
        playerNode.scheduleBuffer(pcmBuffer) { [weak self] in
            self?.networkQueue.async {
                guard let self = self else { return }
                self.pendingBuffers = max(0, self.pendingBuffers - 1)
            }
        }

        DispatchQueue.main.async {
            self.audioLevel = min(1.0, peak * 1.4)
            for i in 0..<16 {
                self.spectrumBars[i] = self.spectrumBars[i] * 0.45 + bars[i] * 0.55
            }
        }
    }

    // MARK: - Lightweight HTTP Remote Control Server (Port 50006)

    private func startControlListener() {
        guard controlListener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let nwPort = NWEndpoint.Port(rawValue: controlPort) else { return }
            let listener = try NWListener(using: params, on: nwPort)
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleControlConnection(conn)
            }
            listener.start(queue: controlQueue)
            self.controlListener = listener
        } catch {
            // Non-fatal if control port fails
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
                        case "preset":
                            if let raw = item.value, let p = EQPreset.allCases.first(where: { $0.rawValue.lowercased() == raw.lowercased() }) {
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
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            let addr = ptr.pointee.ifa_addr.pointee
            if (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
               addr.sa_family == UInt8(AF_INET) {
                let name = String(cString: ptr.pointee.ifa_name)
                if name == "en0" {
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
                        address = String(cString: hostname)
                        break
                    }
                }
            }
        }
        return address
    }
}
