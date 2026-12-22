import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var server = AudioStreamServer(port: 50005)
    @State private var keepScreenAwake: Bool = false

    var body: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(colors: [Color(red: 0.06, green: 0.07, blue: 0.11), Color.black]),
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 28) {
                // Header
                VStack(spacing: 6) {
                    Text("LISTENER")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .tracking(4)
                        .foregroundColor(.gray)

                    Text(server.statusText)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundColor(server.isConnected ? .green : .white)
                        .multilineTextAlignment(.center)
                }

                // Visual Speaker Ring
                ZStack {
                    Circle()
                        .stroke(
                            server.isConnected ? Color.green.opacity(0.25) : Color.blue.opacity(0.2),
                            lineWidth: 16
                        )
                        .frame(width: 190, height: 190)
                        .scaleEffect(1.0 + CGFloat(server.audioLevel) * 0.18)
                        .animation(.easeOut(duration: 0.08), value: server.audioLevel)

                    Circle()
                        .fill(Color.white.opacity(0.06))
                        .frame(width: 160, height: 160)

                    Image(systemName: server.isMuted ? "speaker.slash.fill" : (server.isConnected ? "hifispeaker.fill" : "dot.radiowaves.left.and.right"))
                        .font(.system(size: 62, weight: .light))
                        .foregroundColor(server.isMuted ? .red : (server.isConnected ? .green : .cyan))
                }
                .padding(.vertical, 8)

                // Connection Info Card
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ALAMAT IP & PORT IPAD")
                                .font(.caption)
                                .foregroundColor(.gray)
                            Text("\(server.ipAddress) : \(String(server.port))")
                                .font(.system(size: 22, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                        }
                        Spacer()
                        Button(action: { server.refreshIPAddress() }) {
                            Image(systemName: "arrow.clockwise")
                                .font(.title3)
                                .foregroundColor(.cyan)
                                .padding(10)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Circle())
                        }
                    }

                    if server.isConnected {
                        Divider().background(Color.white.opacity(0.15))
                        HStack {
                            Text("Pengirim:")
                                .font(.caption)
                                .foregroundColor(.gray)
                            Spacer()
                            Text(server.clientAddress)
                                .font(.caption.monospaced())
                                .foregroundColor(.green)
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: 460)
                .background(Color.white.opacity(0.06))
                .cornerRadius(16)

                // Controls Card
                VStack(spacing: 16) {
                    HStack(spacing: 14) {
                        Button(action: { server.isMuted.toggle() }) {
                            Image(systemName: server.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.title3)
                                .foregroundColor(server.isMuted ? .red : .white)
                                .frame(width: 36)
                        }

                        Slider(value: $server.volume, in: 0...1)
                            .accentColor(.green)

                        Text("\(Int(server.volume * 100))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundColor(.gray)
                            .frame(width: 44, alignment: .trailing)
                    }

                    Divider().background(Color.white.opacity(0.15))

                    Toggle(isOn: $keepScreenAwake) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Layar Tetap Menyala")
                                .font(.subheadline)
                                .foregroundColor(.white)
                            Text("Matikan opsi ini jika ingin layar mati saat audio berjalan")
                                .font(.caption2)
                                .foregroundColor(.gray)
                        }
                    }
                    .toggleStyle(SwitchToggleStyle(tint: .cyan))
                    .onChange(of: keepScreenAwake) { enabled in
                        UIApplication.shared.isIdleTimerDisabled = enabled
                    }
                }
                .padding(18)
                .frame(maxWidth: 460)
                .background(Color.white.opacity(0.06))
                .cornerRadius(16)
            }
            .padding(24)
        }
        .onAppear {
            server.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
