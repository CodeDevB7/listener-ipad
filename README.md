# Listener — iPad Speaker Dock (Wi-Fi)

Proyek ini berisi aplikasi native iPadOS 15+ bernama **Listener** (dibangun otomatis jadi `.ipa` lewat GitHub Actions tanpa perlu Mac) beserta skrip pengirim audio sistem dari Windows.

## Isi Paket
- `project.yml` & `Sources/` — Kode Swift aplikasi **Listener** (SwiftUI + `Network.framework` + `AVAudioEngine`, mendukung *background audio*).
- `.github/workflows/build.yml` — Workflow GitHub Actions (`macos-latest`) untuk mem-build `Listener.ipa` secara otomatis.
- `windows_sender/` — Skrip Python untuk menangkap semua suara Windows (WASAPI Loopback) dan mengirimkannya ke iPad lewat Wi-Fi.

## Cara Build `.ipa` Tanpa Mac (GitHub Actions)
1. Ekstrak file zip ini, lalu buat repository baru di GitHub (disarankan **Public** agar kuota GitHub Actions macOS gratis tanpa batas).
2. Upload semua file dan folder (pastikan folder tersembunyi `.github/workflows/build.yml` ikut ter-upload) ke branch `main`.
3. Buka tab **Actions** di repository GitHub kamu, tunggu workflow **Build Listener IPA (Unsigned)** selesai (sekitar 2–3 menit).
4. Klik hasil build yang selesai, lalu unduh artifact **Listener-iPadOS-IPA** dan ekstrak `Listener.ipa`.

## Cara Install di iPad Air 2 (Jailbreak / iPadOS 15)
- **Disarankan (TrollStore):** Unduh `Listener.ipa` langsung di iPad lalu buka/bagikan ke **TrollStore**. Aplikasi akan terpasang permanen bahkan setelah iPad *restart*.
- **Alternatif (Filza + AppSync Unified):** Pastikan tweak **AppSync Unified** terpasang, lalu ketuk `Listener.ipa` di Filza dan pilih **Install**.

## Cara Menggunakan
1. Pastikan iPad dan PC Windows terhubung ke **Wi-Fi yang sama**.
2. Buka aplikasi **Listener** di iPad. Saat pertama kali dibuka, pilih **Allow / Izinkan** pada popup izin *Local Network*.
3. Catat alamat IP yang muncul di layar iPad (contoh: `192.168.1.15`).
4. Di Windows, buka Command Prompt / PowerShell di dalam folder `windows_sender`:
   ```bash
   pip install -r requirements.txt
   python sender.py 192.168.1.15
   ```
5. Putar musik, YouTube, atau video di Windows—suaranya akan langsung keluar dari speaker iPad. Kamu juga bisa mematikan layar iPad dan audio akan tetap berjalan di *background*.
