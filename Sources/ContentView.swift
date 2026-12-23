import SwiftUI
import UIKit

struct LiquidGlassCard<Content: View>: View {
    let cornerRadius: CGFloat
    let content: Content

    init(cornerRadius: CGFloat = 26, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .padding(18)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.09),
                                    Color.white.opacity(0.02),
                                    Color.black.opacity(0.14)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.45),
                                Color.white.opacity(0.08),
                                Color.white.opacity(0.22)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.1
                    )
            )
            .shadow(color: Color.black.opacity(0.35), radius: 20, x: 0, y: 12)
    }
}

struct ContentView: View {
    @StateObject private var server = AudioStreamServer(audioPort: 50005, controlPort: 50006, micPort: 50007)
    @ObservedObject private var l10n = LocalizationManager.shared
    @State private var keepScreenAwake: Bool = true
    @State private var nightMode: Bool = false
    @State private var showEQ: Bool = false
    @State private var showLanguageSheet: Bool = false
    @State private var savedBrightness: CGFloat = UIScreen.main.brightness
    @State private var now: Date = Date()

    private let clockTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let bandLabels = ["60Hz", "230Hz", "910Hz", "3.6k", "12k"]

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dateFormatters: [AppLanguage: DateFormatter] = {
        var map: [AppLanguage: DateFormatter] = [:]
        for lang in AppLanguage.allCases {
            let f = DateFormatter()
            f.locale = Locale(identifier: lang.localeIdentifier)
            f.dateFormat = lang == .ja ? "yyyy年M月d日 EEEE" : "EEEE, d MMMM yyyy"
            map[lang] = f
        }
        return map
    }()

    private var accentColor: Color {
        if nightMode { return Color(red: 0.95, green: 0.45, blue: 0.22) }
        if server.isMuted { return .red }
        return server.isConnected ? Color(red: 0.22, green: 0.92, blue: 0.56) : Color(red: 0.25, green: 0.84, blue: 1.0)
    }

    var body: some View {
        ZStack {
            SystemVolumeBridge()
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            // Ambient Liquid Glass Backdrop Orbs
            ZStack {
                Color(red: 0.03, green: 0.04, blue: 0.07).ignoresSafeArea()

                Circle()
                    .fill(nightMode
                        ? Color(red: 0.45, green: 0.12, blue: 0.04).opacity(0.35)
                        : (server.isConnected ? Color.green.opacity(0.28) : Color.cyan.opacity(0.30)))
                    .frame(width: 460, height: 460)
                    .blur(radius: 120)
                    .offset(x: -170, y: -230)

                Circle()
                    .fill(nightMode
                        ? Color(red: 0.30, green: 0.06, blue: 0.02).opacity(0.25)
                        : (server.micEnabled ? Color.pink.opacity(0.28) : Color.indigo.opacity(0.32)))
                    .frame(width: 480, height: 480)
                    .blur(radius: 130)
                    .offset(x: 190, y: 210)
            }
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    // Floating Liquid Glass Top Pill Bar
                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(accentColor)
                                .frame(width: 9, height: 9)
                                .shadow(color: accentColor.opacity(0.8), radius: 6)
                            Text(server.statusText)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundColor(.white.opacity(0.95))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))

                        Spacer()

                        Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { showLanguageSheet = true } }) {
                            Text(l10n.language.shortCode)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .frame(width: 42, height: 42)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                        }

                        Button(action: { toggleNightMode() }) {
                            Image(systemName: nightMode ? "sun.max.fill" : "moon.stars.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(nightMode ? .orange : .white)
                                .frame(width: 42, height: 42)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                        }

                        Button(action: { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { showEQ.toggle() } }) {
                            Image(systemName: "slider.vertical.3")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(showEQ ? accentColor : .white)
                                .frame(width: 42, height: 42)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                        }
                    }
                    .frame(maxWidth: 580)

                    // StandBy Digital Clock + Spectrum Visualizer
                    VStack(spacing: 6) {
                        Text(Self.timeFormatter.string(from: now))
                            .font(.system(size: 86, weight: .ultraLight, design: .rounded))
                            .foregroundColor(nightMode ? Color(red: 0.95, green: 0.48, blue: 0.25) : .white)
                            .shadow(color: accentColor.opacity(0.25), radius: 18)

                        Text((Self.dateFormatters[l10n.language] ?? Self.dateFormatters[.en]!).string(from: now))
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.62))

                        HStack(alignment: .bottom, spacing: 7) {
                            ForEach(0..<16, id: \.self) { idx in
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [accentColor, accentColor.opacity(0.45)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(width: 12, height: max(8, CGFloat(server.spectrumBars[idx]) * 78))
                                    .opacity(server.isConnected ? 0.95 : 0.28)
                                    .animation(.easeOut(duration: 0.08), value: server.spectrumBars[idx])
                            }
                        }
                        .frame(height: 84, alignment: .bottom)
                        .padding(.top, 10)
                    }

                    // Liquid Glass Connection & Bonjour Card
                    LiquidGlassCard {
                        VStack(spacing: 12) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(l10n.t("dock_header"))
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .tracking(1.2)
                                        .foregroundColor(.white.opacity(0.55))
                                    Text("\(server.ipAddress) : \(String(server.audioPort))")
                                        .font(.system(size: 20, weight: .semibold, design: .monospaced))
                                        .foregroundColor(nightMode ? .orange : .white)
                                }
                                Spacer()
                                Button(action: { server.refreshIPAddress() }) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(accentColor)
                                        .frame(width: 38, height: 38)
                                        .background(Color.white.opacity(0.09), in: Circle())
                                }
                            }

                            Divider().background(Color.white.opacity(0.14))

                            HStack {
                                Label(server.deviceName, systemImage: "ipad.landscape")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.72))
                                Spacer()
                                Text(server.isConnected ? server.activeCodec.rawValue : "EQ: \(server.selectedPreset.rawValue)")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(accentColor.opacity(0.18), in: Capsule())
                                    .foregroundColor(accentColor)
                            }
                        }
                    }
                    .frame(maxWidth: 580)

                    // External Mic Glass Card
                    LiquidGlassCard {
                        VStack(spacing: 10) {
                            Toggle(isOn: Binding(
                                get: { server.micEnabled },
                                set: { server.setMicEnabled($0) }
                            )) {
                                HStack(spacing: 12) {
                                    Image(systemName: server.micEnabled ? "mic.fill" : "mic.slash.fill")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(server.micEnabled ? .pink : .white.opacity(0.6))
                                        .frame(width: 36, height: 36)
                                        .background(
                                            (server.micEnabled ? Color.pink.opacity(0.22) : Color.white.opacity(0.08)),
                                            in: Circle()
                                        )

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(l10n.t("mic_title"))
                                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                                .foregroundColor(.white)
                                            if server.micClientConnected {
                                                Text(l10n.t("live_badge"))
                                                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.pink, in: Capsule())
                                                    .foregroundColor(.white)
                                            }
                                        }
                                        Text(server.micStatusText)
                                            .font(.caption2)
                                            .foregroundColor(server.micEnabled ? .pink : .white.opacity(0.55))
                                    }
                                }
                            }
                            .toggleStyle(SwitchToggleStyle(tint: .pink))

                            if server.micEnabled {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.10))
                                        Capsule()
                                            .fill(LinearGradient(colors: [.pink, .orange], startPoint: .leading, endPoint: .trailing))
                                            .frame(width: max(6, geo.size.width * CGFloat(server.micLevel)))
                                            .animation(.easeOut(duration: 0.08), value: server.micLevel)
                                    }
                                }
                                .frame(height: 6)
                            }
                        }
                    }
                    .frame(maxWidth: 580)

                    // Expandable 5-Band EQ Liquid Glass Card
                    if showEQ {
                        LiquidGlassCard {
                            VStack(spacing: 14) {
                                HStack {
                                    Text(l10n.t("eq_header"))
                                        .font(.caption.bold())
                                        .tracking(1.2)
                                        .foregroundColor(.white.opacity(0.6))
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
                                                    .padding(.horizontal, 14)
                                                    .padding(.vertical, 8)
                                                    .background(
                                                        server.selectedPreset == preset
                                                            ? accentColor
                                                            : Color.white.opacity(0.10),
                                                        in: Capsule()
                                                    )
                                                    .foregroundColor(server.selectedPreset == preset ? .black : .white)
                                            }
                                        }
                                    }
                                }

                                VStack(spacing: 10) {
                                    ForEach(0..<5, id: \.self) { idx in
                                        HStack(spacing: 10) {
                                            Text(bandLabels[idx])
                                                .font(.caption.monospacedDigit())
                                                .foregroundColor(.white.opacity(0.65))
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
                                                .foregroundColor(.white.opacity(0.65))
                                                .frame(width: 48, alignment: .trailing)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: 580)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }

                    // Real System Volume & Smart Dock Wake Control Card
                    LiquidGlassCard {
                        VStack(spacing: 14) {
                            HStack(spacing: 14) {
                                Button(action: { server.isMuted.toggle() }) {
                                    Image(systemName: server.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(server.isMuted ? .red : accentColor)
                                        .frame(width: 36, height: 36)
                                        .background(Color.white.opacity(0.08), in: Circle())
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
                                    .foregroundColor(.white.opacity(0.75))
                                    .frame(width: 46, alignment: .trailing)
                            }

                            Divider().background(Color.white.opacity(0.14))

                            Toggle(isOn: $keepScreenAwake) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l10n.t("awake_title"))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.white)
                                    Text(l10n.t("awake_sub"))
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.55))
                                }
                            }
                            .toggleStyle(SwitchToggleStyle(tint: accentColor))
                            .onChange(of: keepScreenAwake) { enabled in
                                UIApplication.shared.isIdleTimerDisabled = enabled
                            }
                        }
                    }
                    .frame(maxWidth: 580)
                }
                .padding(24)
            }

            // First-Launch & On-Demand Liquid Glass Language Picker Overlay
            if l10n.needsLanguageSelection || showLanguageSheet {
                ZStack {
                    Color.black.opacity(0.68)
                        .ignoresSafeArea()
                        .onTapGesture {
                            if !l10n.needsLanguageSelection {
                                showLanguageSheet = false
                            }
                        }

                    LiquidGlassCard(cornerRadius: 28) {
                        VStack(spacing: 16) {
                            Image(systemName: "globe")
                                .font(.system(size: 32, weight: .medium))
                                .foregroundColor(accentColor)

                            VStack(spacing: 4) {
                                Text(l10n.t("choose_lang_title"))
                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                    .foregroundColor(.white)
                                Text(l10n.t("choose_lang_subtitle"))
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.65))
                                    .multilineTextAlignment(.center)
                            }

                            VStack(spacing: 10) {
                                ForEach(AppLanguage.allCases) { lang in
                                    Button(action: {
                                        l10n.selectLanguage(lang)
                                        server.refreshLocalizedStatuses()
                                        withAnimation(.easeOut(duration: 0.2)) {
                                            showLanguageSheet = false
                                        }
                                    }) {
                                        HStack {
                                            Text(lang.displayName)
                                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                            Spacer()
                                            Text(lang.shortCode)
                                                .font(.caption.bold())
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Color.white.opacity(0.12), in: Capsule())
                                        }
                                        .foregroundColor(l10n.language == lang && !l10n.needsLanguageSelection ? .black : .white)
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 13)
                                        .background(
                                            l10n.language == lang && !l10n.needsLanguageSelection
                                                ? accentColor
                                                : Color.white.opacity(0.10),
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        )
                                    }
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxWidth: 360)
                    .padding(24)
                }
                .transition(.opacity)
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
