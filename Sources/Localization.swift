import Foundation
import Combine

enum AppLanguage: String, CaseIterable, Identifiable {
    case id = "id"
    case en = "en"
    case de = "de"
    case ja = "ja"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .id: return "Indonesia"
        case .en: return "English"
        case .de: return "Deutsch"
        case .ja: return "日本語"
        }
    }

    var shortCode: String { rawValue.uppercased() }

    var localeIdentifier: String {
        switch self {
        case .id: return "id_ID"
        case .en: return "en_US"
        case .de: return "de_DE"
        case .ja: return "ja_JP"
        }
    }
}

final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()

    private let storageKey = "listener_app_language_v2_2"

    @Published var language: AppLanguage
    @Published var needsLanguageSelection: Bool

    private init() {
        if let saved = UserDefaults.standard.string(forKey: storageKey),
           let lang = AppLanguage(rawValue: saved) {
            self.language = lang
            self.needsLanguageSelection = false
        } else {
            self.language = .id
            self.needsLanguageSelection = true
        }
    }

    func selectLanguage(_ lang: AppLanguage) {
        language = lang
        UserDefaults.standard.set(lang.rawValue, forKey: storageKey)
        needsLanguageSelection = false
    }

    func t(_ key: String) -> String {
        return Self.table[language]?[key] ?? Self.table[.en]?[key] ?? key
    }

    static let table: [AppLanguage: [String: String]] = [
        .id: [
            "choose_lang_title": "Pilih Bahasa",
            "choose_lang_subtitle": "Anda dapat mengubahnya kapan saja di pojok kanan atas.",
            "status_starting": "Memulai...",
            "status_standby": "Standby • Siap Menerima",
            "status_connected": "Terhubung • Memutar Audio",
            "status_stopped": "Berhenti",
            "ip_searching": "Mencari IP...",
            "ip_no_wifi": "Wi-Fi tidak terhubung",
            "dock_header": "WI-FI DOCK • BONJOUR AUTO-DISCOVERY",
            "mic_title": "iPad External Mic (AEC + Noise Cancel)",
            "mic_off_status": "Mic Nonaktif (Mode Musik Maksimal)",
            "mic_denied": "Izin mikrofon ditolak di Settings",
            "mic_active_aec": "Mic Aktif (AEC + Noise Cancel) • Port 50007",
            "mic_active_std": "Mic Aktif (Mode Standar) • Port 50007",
            "mic_connected_aec": "Mic Terhubung ke PC (AEC + Noise Cancel)",
            "mic_connected_std": "Mic Terhubung ke PC",
            "mic_standby": "Mic Standby • Port 50007",
            "eq_header": "EQUALIZER 5-BAND",
            "awake_title": "Layar Tetap Menyala (Smart Dock)",
            "awake_sub": "Matikan jika ingin layar tidur sambil audio tetap berjalan",
            "live_badge": "LIVE"
        ],
        .en: [
            "choose_lang_title": "Choose Language",
            "choose_lang_subtitle": "You can change this anytime from the top-right corner.",
            "status_starting": "Starting...",
            "status_standby": "Standby • Ready to Receive",
            "status_connected": "Connected • Playing Audio",
            "status_stopped": "Stopped",
            "ip_searching": "Finding IP...",
            "ip_no_wifi": "Wi-Fi not connected",
            "dock_header": "WI-FI DOCK • BONJOUR AUTO-DISCOVERY",
            "mic_title": "iPad External Mic (AEC + Noise Cancel)",
            "mic_off_status": "Mic Off (Max Music Quality Mode)",
            "mic_denied": "Microphone permission denied in Settings",
            "mic_active_aec": "Mic Active (AEC + Noise Cancel) • Port 50007",
            "mic_active_std": "Mic Active (Standard Mode) • Port 50007",
            "mic_connected_aec": "Mic Connected to PC (AEC + Noise Cancel)",
            "mic_connected_std": "Mic Connected to PC",
            "mic_standby": "Mic Standby • Port 50007",
            "eq_header": "5-BAND EQUALIZER",
            "awake_title": "Keep Screen Awake (Smart Dock)",
            "awake_sub": "Turn off to let the screen sleep while audio keeps playing",
            "live_badge": "LIVE"
        ],
        .de: [
            "choose_lang_title": "Sprache wählen",
            "choose_lang_subtitle": "Jederzeit über die Schaltfläche oben rechts änderbar.",
            "status_starting": "Wird gestartet...",
            "status_standby": "Standby • Empfangsbereit",
            "status_connected": "Verbunden • Wiedergabe läuft",
            "status_stopped": "Gestoppt",
            "ip_searching": "IP-Adresse wird gesucht...",
            "ip_no_wifi": "Kein WLAN verbunden",
            "dock_header": "WLAN-DOCK • BONJOUR-ERKENNUNG",
            "mic_title": "Externes iPad-Mikrofon (Echo- & Geräuschunterdr.)",
            "mic_off_status": "Mikrofon aus (Maximale Musikqualität)",
            "mic_denied": "Mikrofonzugriff in den Einstellungen verweigert",
            "mic_active_aec": "Mikrofon aktiv (AEC & Geräuschunterdr.) • Port 50007",
            "mic_active_std": "Mikrofon aktiv (Standard) • Port 50007",
            "mic_connected_aec": "Mit PC verbunden (AEC & Geräuschunterdr.)",
            "mic_connected_std": "Mikrofon mit PC verbunden",
            "mic_standby": "Mikrofon im Standby • Port 50007",
            "eq_header": "5-BAND-EQUALIZER",
            "awake_title": "Display aktiviert lassen (Smart Dock)",
            "awake_sub": "Deaktivieren, damit sich das Display während der Wiedergabe automatisch sperrt",
            "live_badge": "LIVE"
        ],
        .ja: [
            "choose_lang_title": "言語を選択",
            "choose_lang_subtitle": "右上のボタンからいつでも変更できます。",
            "status_starting": "起動中...",
            "status_standby": "待機中 • 受信可能",
            "status_connected": "接続済み • 再生中",
            "status_stopped": "停止中",
            "ip_searching": "IPアドレスを取得中...",
            "ip_no_wifi": "Wi-Fi未接続",
            "dock_header": "WI-FI ドック • BONJOUR 自動検出",
            "mic_title": "iPad 外部マイク（エコー・ノイズ抑制）",
            "mic_off_status": "マイクオフ（高音質ミュージックモード）",
            "mic_denied": "「設定」でマイクへのアクセスが許可されていません",
            "mic_active_aec": "マイクオン（エコー・ノイズ抑制）• ポート 50007",
            "mic_active_std": "マイクオン（標準モード）• ポート 50007",
            "mic_connected_aec": "PCとマイク接続中（エコー・ノイズ抑制）",
            "mic_connected_std": "PCとマイク接続中",
            "mic_standby": "マイク待機中 • ポート 50007",
            "eq_header": "5バンド イコライザー",
            "awake_title": "画面スリープを防止（スマートドック）",
            "awake_sub": "オフにすると、音声再生中でも画面が自動ロックされます",
            "live_badge": "LIVE"
        ]
    ]
}
