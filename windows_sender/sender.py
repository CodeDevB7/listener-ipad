import socket
import sys
import time
import numpy as np
import pyaudiowpatch as pyaudio

TARGET_RATE = 48000
TARGET_CHANNELS = 2
PORT = 50005


def get_default_loopback_device(p):
    wasapi_info = p.get_host_api_info_by_type(pyaudio.paWASAPI)
    default_speakers = p.get_device_info_by_index(wasapi_info["defaultOutputDevice"])

    if not default_speakers.get("isLoopbackDevice", False):
        for loopback in p.get_loopback_device_info_generator():
            if default_speakers["name"] in loopback["name"]:
                return loopback
        raise RuntimeError(
            "Perangkat WASAPI loopback tidak ditemukan. Pastikan speaker/audio Windows aktif."
        )
    return default_speakers


def resample_and_format(raw_bytes, src_rate, src_channels):
    samples = np.frombuffer(raw_bytes, dtype=np.int16)

    if src_channels == 1:
        stereo = np.repeat(samples, 2).reshape(-1, 2)
    else:
        stereo = samples.reshape(-1, src_channels)[:, :2]

    if src_rate != TARGET_RATE and len(stereo) > 0:
        src_len = len(stereo)
        dst_len = int(round(src_len * TARGET_RATE / src_rate))
        if dst_len > 0:
            x_old = np.linspace(0, src_len - 1, src_len)
            x_new = np.linspace(0, src_len - 1, dst_len)
            left = np.interp(x_new, x_old, stereo[:, 0])
            right = np.interp(x_new, x_old, stereo[:, 1])
            stereo = np.column_stack((left, right)).astype(np.int16)

    return np.ascontiguousarray(stereo, dtype=np.int16).tobytes()


def stream_to_ipad(ipad_ip, port=PORT):
    p = pyaudio.PyAudio()
    try:
        device = get_default_loopback_device(p)
        src_rate = int(device["defaultSampleRate"])
        src_channels = int(device["maxInputChannels"])
        frames_per_buffer = max(512, int(src_rate * 0.02))  # ~20 ms chunk

        print(f"Sumber audio Windows : {device['name']} ({src_rate} Hz, {src_channels} ch)")
        print(f"Target iPad Listener : {ipad_ip}:{port}")
        print("Tekan Ctrl+C untuk berhenti.\n")

        while True:
            sock = None
            stream = None
            try:
                sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                sock.settimeout(5.0)
                print(f"Menghubungkan ke {ipad_ip}:{port}...")
                sock.connect((ipad_ip, port))
                sock.settimeout(None)
                print("Terhubung! Semua suara Windows sekarang mengalir ke iPad.")

                stream = p.open(
                    format=pyaudio.paInt16,
                    channels=src_channels,
                    rate=src_rate,
                    input=True,
                    input_device_index=device["index"],
                    frames_per_buffer=frames_per_buffer,
                )

                while True:
                    raw_data = stream.read(frames_per_buffer, exception_on_overflow=False)
                    payload = resample_and_format(raw_data, src_rate, src_channels)
                    sock.sendall(payload)

            except KeyboardInterrupt:
                print("\nDihentikan oleh pengguna.")
                return
            except Exception as exc:
                print(f"Koneksi terputus ({exc}). Mencoba sambung ulang dalam 2 detik...")
                time.sleep(2)
            finally:
                if stream is not None:
                    stream.stop_stream()
                    stream.close()
                if sock is not None:
                    sock.close()
    finally:
        p.terminate()


if __name__ == "__main__":
    if len(sys.argv) >= 2:
        ip = sys.argv[1].strip()
    else:
        ip = input("Masukkan IP iPad (lihat di aplikasi Listener): ").strip()

    if not ip:
        print("IP iPad tidak boleh kosong.")
        sys.exit(1)

    stream_to_ipad(ip, PORT)
