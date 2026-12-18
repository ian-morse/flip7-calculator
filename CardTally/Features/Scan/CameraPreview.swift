import AVFoundation
import SwiftUI

/// The live camera picture. Keeps itself upright as the phone turns and reports the angle for the photo.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    @Binding var captureAngle: CGFloat

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onAngleChange = { captureAngle = $0 }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onAngleChange: ((CGFloat) -> Void)?
        private var reportedAngle: CGFloat?

        override func layoutSubviews() {
            super.layoutSubviews()
            let angle: CGFloat = switch window?.windowScene?.interfaceOrientation {
            case .landscapeRight: 0
            case .landscapeLeft: 180
            case .portraitUpsideDown: 270
            default: 90
            }
            if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            guard angle != reportedAngle else { return }
            reportedAngle = angle
            Task { onAngleChange?(angle) }
        }
    }
}
