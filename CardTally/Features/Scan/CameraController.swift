@preconcurrency import AVFoundation
import Foundation

/// Runs the camera. All capture work happens on one background queue, as Apple recommends.
nonisolated final class CameraController: NSObject, @unchecked Sendable {
    enum Failure: Error { case unavailable, captureFailed }

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.threehippies.cardtally.camera")
    // Only touched on `queue`.
    private var isConfigured = false
    private var pending: CheckedContinuation<Data, any Error>?

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                do {
                    try configure()
                    if !session.isRunning { session.startRunning() }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            finish(.failure(Failure.captureFailed))
        }
    }

    /// `angle` is the phone's current rotation, so the photo is saved the right way up.
    func takePhoto(angle: CGFloat) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard session.isRunning, pending == nil, let connection = output.connection(with: .video) else {
                    continuation.resume(throwing: Failure.captureFailed)
                    return
                }
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                pending = continuation
                output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
            }
        }
    }

    private func configure() throws {
        guard !isConfigured else { return }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw Failure.unavailable
        }
        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Failure.unavailable }
        session.addInput(input)
        session.addOutput(output)
        isConfigured = true
    }

    private func finish(_ result: Result<Data, any Error>) {
        pending?.resume(with: result)
        pending = nil
    }
}

nonisolated extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let data = photo.fileDataRepresentation()
        queue.async { [self] in
            if let data, error == nil { finish(.success(data)) } else { finish(.failure(error ?? Failure.captureFailed)) }
        }
    }
}
