import Foundation
import MediaPlayer
import AVFoundation
import SwiftUI
import UIKit

/// Controls the real iPadOS system volume (Control Center / hardware volume) via a hidden MPVolumeView.
final class SystemVolumeController: ObservableObject {
    static let shared = SystemVolumeController()

    fileprivate let volumeView: MPVolumeView = {
        let v = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        v.showsRouteButton = false
        return v
    }()

    private var volumeObservation: NSKeyValueObservation?
    var onSystemVolumeChanged: ((Float) -> Void)?

    private init() {
        startObserving()
    }

    var currentSystemVolume: Float {
        AVAudioSession.sharedInstance().outputVolume
    }

    func startObserving() {
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let newVal = change.newValue else { return }
            DispatchQueue.main.async {
                self?.onSystemVolumeChanged?(newVal)
            }
        }
    }

    func setSystemVolume(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let slider = self.volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider {
                slider.setValue(clamped, animated: false)
                slider.sendActions(for: .touchUpInside)
            }
        }
    }
}

/// Invisible UIViewRepresentable that keeps MPVolumeView attached to the active window hierarchy.
struct SystemVolumeBridge: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        container.alpha = 0.01
        container.isUserInteractionEnabled = false
        let volView = SystemVolumeController.shared.volumeView
        volView.removeFromSuperview()
        volView.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        container.addSubview(volView)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
