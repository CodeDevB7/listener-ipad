import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var server = AudioStreamServer(audioPort: 50005, controlPort: 50006)
    @State private var keepScreenAwake: Bool = true
    @State private var nightMode: Bool = false
    @State private var showEQ: Bool = false
    @State private var savedBrightness: CGFloat = UIScreen.main.brightness
    @State private var now: Date = Date()

    private let clockTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let bandLabels = ["60Hz", "230Hz", "910Hz", "3.6k", "12k"]

    private var accentColor: Color {
        if nightMode { return Color(red: 0.85, green: 0.35, blue: 0.15) }
        if server.isMuted { return .red }
        return server.isConnected ? .green : .cyan
    }

    private var timeString: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: now)
    }

    private var dateString: String {
        let f = DateFormatter()
        f.dateFormat = "EEEE, d MMMM yyyy"
        return f.string(from: now)
    }

    var body: some View {
        ZStack {
            SystemVolumeBridge()
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            LinearGradient(
                gradient: Gradient(colors: nightMode
                    ? [Color.black, Color(red: 0.05, green: 0.02, blue: 0.01)]
                    : [Color(red: 0.06, green: 0.08, blue: 0.13), Color.black]),
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    // Top Bar
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("LISTENER DOCK")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .tracking(3)
                                .foregroundColor(.gray)
                            Text(server.statusText)
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .foregroundColor(accentColor)
                        }
                        Spacer()
                        Button(action: { toggleNightMode() }) {
                            Image(systemName: nightMode ? "sun.max.fill" : "moon.fill")
                                .font(.title3)
                                .foregroundColor(nightMode ? .orange : .cyan)
                                .padding(10)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Circle())
                        }
                        Button(action: { withAnimation { showEQ.toggle() } }) {
                            Image(systemName: "slider.vertical.3")
                                .font(.title3)
                                .foregroundColor(showEQ ? accentColor : .white)
                                .padding(10)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Circle())
                        }
                    }
                    .frame(maxWidth: 560)

                    // Smart Dock Digital Clock
                    VStack(spacing: 4) {
                        Text(timeString)
                            .font(.system(size: 76, weight: .thin, design: .rounded))
                            .foregroundColor(nightMode ? Color(red: 0.9, green: 0.4, blue: 0.2) : .white)
                        Text(dateString)
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundColor(.gray)
                    }
                    .padding(.top, 4)

                    // 16-Bar Live Spectrum Visualizer
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(0..<16, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 4)
                                .fill(accentColor.opacity(server.isConnected ? 0.9 : 0.25))
                                .frame(width: 14, height: max(8, CGFloat(server.spectrumBars[idx]) * 86))
                                .animation(.easeOut(duration: 0.08), value: server.spectrumBars[idx])
                        }
                    }
                    .frame(height: 92, alignment: .bottom)
                    .padding(.vertical, 4)

                    // Connection & Auto-Discovery Info Card
                    VStack(spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("IP & AUTO-DISCOVERY (BONJOUR)")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                                Text("\(server.ipAddress) : \(String(server.audioPort))")
                                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                                    .foregroundColor(nightMode ? .orange : .white)
                            }
                            Spacer()
                            Button(action: { server.refreshIPAddress() }) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.body)
                                    .foregroundColor(accentColor)
                                    .padding(9)
                                    .background(Color.white.opacity(0.08))
                                    .clipShape(Circle())
                            }
                        }

                        Divider().background(Color.white.opacity(0.12))

                        HStack {
                            Text("Nama Perangkat: \(server.deviceName)")
                                .font(.caption)
                                .foregroundColor(.gray)
                            Spacer()
                            if server.isConnected {
                                Text(server.activeCodec.rawValue)
                                    .font(.caption.bold())
                                    .foregroundColor(accentColor)
                            } else {
                                Text("EQ: \(server.selectedPreset.rawValue)")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 560)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(16)

                    // Equalizer Panel (Expandable)
                    if showEQ {
                        VStack(spacing: 14) {
                            HStack {
                                Text("EQUALIZER (5-BAND)")
                                    .font(.caption.bold())
                                    .foregroundColor(.gray)
                                Spacer()
                                Text(server.selectedPreset.rawValue)
                                    .font(.caption.bold())
                                    .foregroundColor(accentColor)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(EQPreset.allCases) { preset in
                                        Button(action: { server.applyPreset(preset) }) {
                                            Text(preset.rawValue)
                                                .font(.caption.bold())
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .background(server.selectedPreset == preset ? accentColor : Color.white.opacity(0.08))
                                                .foregroundColor(server.selectedPreset == preset ? .black : .white)
                                                .cornerRadius(10)
                                        }
                                    }
                                }
                            }

                            VStack(spacing: 10) {
                                ForEach(0..<5, id: \.self) { idx in
                                    HStack(spacing: 10) {
                                        Text(bandLabels[idx])
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(.gray)
                                            .frame(width: 44, alignment: .leading)
                                        Slider(
                                            value: Binding(
                                                get: { server.eqGains[idx] },
                                                set: { server.setBandGain(index: idx, gain: $0) }
                                            ),
                                            in: -12...12,
                                            step: 1
                                        )
                                        .accentColor(accentColor)
                                        Text(String(format: "%+.0f dB", server.eqGains[idx]))
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(.gray)
                                            .frame(width: 48, alignment: .trailing)
                                    }
                                }
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: 560)
                        .background(Color.white.opacity(0.05))
                        .cornerRadius(16)
                    }

                    // Volume & Screen Controls
                    VStack(spacing: 14) {
                        HStack(spacing: 14) {
                            Button(action: { server.isMuted.toggle() }) {
                                Image(systemName: server.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.title3)
                                    .foregroundColor(server.isMuted ? .red : accentColor)
                                    .frame(width: 34)
                            }
                            Slider(
                                value: Binding(
                                    get: { server.volume },
                                    set: { server.setSystemVolume($0) }
                                ),
                                in: 0...1
                            )
                            .accentColor(accentColor)
                            Text("\(Int(server.volume * 100))%")
                                .font(.subheadline.monospacedDigit())
                                .foregroundColor(.gray)
                                .frame(width: 44, alignment: .trailing)
                        }

                        Divider().background(Color.white.opacity(0.12))

                        Toggle(isOn: $keepScreenAwake) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Layar Tetap Menyala (Smart Dock)")
                                    .font(.subheadline)
                                    .foregroundColor(.white)
                                Text("Matikan jika ingin layar tidur sambil audio jalan di background")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }
                        }
                        .toggleStyle(SwitchToggleStyle(tint: accentColor))
                        .onChange(of: keepScreenAwake) { enabled in
                            UIApplication.shared.isIdleTimerDisabled = enabled
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 560)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(16)
                }
                .padding(24)
            }
        }
        .onReceive(clockTimer) { date in
            now = date
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
            server.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if nightMode {
                UIScreen.main.brightness = savedBrightness
            }
        }
    }

    private func toggleNightMode() {
        nightMode.toggle()
        if nightMode {
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 0.08
        } else {
            UIScreen.main.brightness = savedBrightness
        }
    }
}
