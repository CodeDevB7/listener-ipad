import Foundation
import Network
import AVFoundation
import Combine

final class AudioStreamServer: ObservableObject {
    @Published var isListening: Bool = false
    @Published var isConnected: Bool = false
    @Published var statusText: String = "Memulai..."
    @Published var clientAddress: String = "-"
    @Published var ipAddress: String = "Mencari IP..."
    @Published var audioLevel: Float = 0.0
    @Published var volume: Float = 1.0 {
        didSet {
            engine.mainMixerNode.outputVolume = isMuted ? 0.0 : volume
        }
    }
    @Published var isMuted: Bool = false {
        didSet {
            engine.mainMixerNode.outputVolume = isMuted ? 0.0 : volume
        }
    }

    let port: UInt16
    private let sampleRate: Double = 48000.0
    private let channels: AVAudioChannelCount = 2
    private let framesPerBuffer: AVAudioFrameCount = 1024
    private var bytesPerChunk: Int { Int(framesPerBuffer) * Int(channels) * MemoryLayout<Int16>.size }

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var audioFormat: AVAudioFormat!

    private var listener: NWListener?
    private var activeConnection: NWConnection?
    private let networkQueue = DispatchQueue(label: "com.local.listener.network", qos: .userInteractive)
    private var receiveBuffer = Data()
    private var pendingBuffers: Int = 0
    private let maxPendingBuffers: Int = 8

    init(port: UInt16 = 50005) {
        self.port = port
        self.audioFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        )!
        setupAudioSession()
        setupAudioEngine()
        refreshIPAddress()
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

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setPreferredSampleRate(sampleRate)
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
        } catch {
            updateStatus("Gagal aktifkan audio: \(error.localizedDescription)")
        }
    }

    private func setupAudioEngine() {
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: audioFormat)
        engine.mainMixerNode.outputVolume = volume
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
        guard listener == nil else { return }
        refreshIPAddress()
        startEngineIfNeeded()

        do {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.allowLocalEndpointReuse = true

            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                updateStatus("Port tidak valid")
                return
            }

            let newListener = try NWListener(using: params, on: nwPort)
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
                    self.restartAfterDelay()
                case .cancelled:
                    DispatchQueue.main.async {
                        self.isListening = false
                    }
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleNewConnection(connection)
            }

            newListener.start(queue: networkQueue)
            self.listener = newListener
        } catch {
            updateStatus("Gagal buka port \(port): \(error.localizedDescription)")
        }
    }

    func stop() {
        activeConnection?.cancel()
        activeConnection = nil
        listener?.cancel()
        listener = nil
        receiveBuffer.removeAll(keepingCapacity: false)
        playerNode.stop()
        engine.stop()
        DispatchQueue.main.async {
            self.isListening = false
            self.isConnected = false
            self.clientAddress = "-"
            self.audioLevel = 0.0
            self.statusText = "Berhenti"
        }
    }

    private func restartAfterDelay() {
        networkQueue.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            self.listener?.cancel()
            self.listener = nil
            self.start()
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        activeConnection?.cancel()
        activeConnection = connection
        receiveBuffer.removeAll(keepingCapacity: true)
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
                    self.statusText = "Menerima audio"
                }
                self.receiveNextChunk(from: connection)
            case .failed, .cancelled:
                if self.activeConnection === connection {
                    self.activeConnection = nil
                    self.receiveBuffer.removeAll(keepingCapacity: true)
                    DispatchQueue.main.async {
                        self.isConnected = false
                        self.clientAddress = "-"
                        self.audioLevel = 0.0
                        self.statusText = "Standby — Menunggu koneksi..."
                    }
                }
            default:
                break
            }
        }
        connection.start(queue: networkQueue)
    }

    private func receiveNextChunk(from connection: NWConnection) {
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

            self.receiveNextChunk(from: connection)
        }
    }

    private func processBufferedAudio() {
        let chunkSize = bytesPerChunk
        while receiveBuffer.count >= chunkSize {
            let chunk = receiveBuffer.prefix(chunkSize)
            receiveBuffer.removeFirst(chunkSize)

            // Jaga latensi tetap rendah jika buffer menumpuk
            if pendingBuffers >= maxPendingBuffers {
                continue
            }

            schedulePCMChunk(chunk)
        }
    }

    private func schedulePCMChunk(_ chunk: Data) {
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: framesPerBuffer),
              let floatChannels = pcmBuffer.floatChannelData else {
            return
        }

        pcmBuffer.frameLength = framesPerBuffer
        let leftChannel = floatChannels[0]
        let rightChannel = floatChannels[1]
        let frameCount = Int(framesPerBuffer)
        var peak: Float = 0.0

        chunk.withUnsafeBytes { rawBuffer in
            guard let int16Ptr = rawBuffer.bindMemory(to: Int16.self).baseAddress else { return }
            let scale: Float = 1.0 / 32768.0
            for i in 0..<frameCount {
                let left = Float(int16Ptr[i * 2]) * scale
                let right = Float(int16Ptr[i * 2 + 1]) * scale
                leftChannel[i] = left
                rightChannel[i] = right
                let mag = max(abs(left), abs(right))
                if mag > peak { peak = mag }
            }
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
        }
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
