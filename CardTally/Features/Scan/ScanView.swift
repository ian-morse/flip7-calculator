import AVFoundation
import CardTallyCore
import PhotosUI
import SwiftUI

/// Take or choose a photo of one player's cards and read them.
struct ScanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let title: String
    let deck: Deck
    let onResult: (CardRecognizer.Result) -> Void

    private enum Phase: Equatable {
        case starting, ready, denied, noCamera, reading, nothingFound
    }

    @State private var phase = Phase.starting
    @State private var camera = CameraController()
    @State private var captureAngle: CGFloat = 90
    @State private var photo: UIImage?
    @State private var libraryItem: PhotosPickerItem?
    @State private var reading: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if phase == .ready {
                CameraPreview(session: camera.session, captureAngle: $captureAngle)
                    .ignoresSafeArea()
                    .accessibilityLabel("Camera")
            }
            if let photo, phase == .reading || phase == .nothingFound {
                Image(uiImage: photo).resizable().scaledToFit().opacity(0.5).accessibilityHidden(true)
            }
            message
        }
        .safeAreaInset(edge: .top) { topBar }
        .safeAreaInset(edge: .bottom) { controls }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .task { await startCamera() }
        .onDisappear {
            reading?.cancel()
            camera.stop()
        }
        .onChange(of: libraryItem) { _, item in
            guard let item else { return }
            libraryItem = nil
            reading = Task { await read { try await item.loadTransferable(type: Data.self) } }
        }
    }

    private var topBar: some View {
        HStack {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.title2.bold())
                .frame(width: 44, height: 44)
            Text(title)
                .font(.title2.bold())
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.black.opacity(0.6))
    }

    @ViewBuilder private var message: some View {
        switch phase {
        case .starting:
            ProgressView().controlSize(.large)
        case .ready:
            EmptyView()
        case .reading:
            VStack(spacing: 16) {
                ProgressView().controlSize(.large)
                Text("Reading the cards…").font(.title2.bold())
            }
        case .denied:
            notice("The camera is turned off", "Turn it on in Settings, choose a photo, or close this and add the cards by hand.") {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.borderedProminent)
            }
        case .noCamera:
            notice("The camera isn't available", "Choose a photo, or close this and add the cards by hand.") {}
        case .nothingFound:
            notice("No cards found", "Get closer, lay the cards flat, and try to avoid glare.") {
                Button("Try Again") { Task { await startCamera() } }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func notice(_ title: String, _ detail: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 12) {
            Text(title).font(.title2.bold())
            Text(detail).multilineTextAlignment(.center)
            action()
        }
        .padding(24)
        .background(.black.opacity(0.7), in: .rect(cornerRadius: 16))
        .padding()
    }

    private var controls: some View {
        ZStack {
            Button {
                reading = Task { await read { try await camera.takePhoto(angle: captureAngle) } }
            } label: {
                Circle().fill(.white).frame(width: 72, height: 72)
                    .padding(6)
                    .overlay { Circle().stroke(.white, lineWidth: 4) }
            }
            .accessibilityLabel("Take photo")
            .disabled(phase != .ready)
            .opacity(phase == .ready ? 1 : 0.3)

            HStack {
                PhotosPicker(selection: $libraryItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.title)
                        .frame(width: 60, height: 60)
                }
                .accessibilityLabel("Choose a photo")
                .disabled(phase == .reading)
                Spacer()
                #if DEBUG
                // The simulator has no camera, so tests can supply a photo instead.
                if let path = ProcessInfo.processInfo.environment["CARDTALLY_TEST_PHOTO"] {
                    Button("Test photo") {
                        reading = Task { await read { try Data(contentsOf: URL(filePath: path)) } }
                    }
                }
                #endif
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.6))
    }

    private func startCamera() async {
        photo = nil
        phase = .starting
        guard AVCaptureDevice.default(for: .video) != nil else { phase = .noCamera; return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { phase = .denied; return }
        do {
            try await camera.start()
            phase = .ready
        } catch {
            phase = .noCamera
        }
    }

    private func read(_ load: () async throws -> Data?) async {
        do {
            // Keep showing the live picture until the photo is in hand.
            guard let data = try await load() else { phase = .nothingFound; return }
            // Decode once, off the main thread, for both the screen and the recognizer.
            guard let image = await Self.decode(data) else { phase = .nothingFound; return }
            guard !Task.isCancelled else { return }
            photo = UIImage(cgImage: image)
            phase = .reading
            let result = try await Self.recognize(image, deck: deck)
            guard !Task.isCancelled else { return }
            guard !result.cards.isEmpty || result.unreadableCount > 0 else {
                phase = .nothingFound
                return
            }
            onResult(result)
            dismiss()
        } catch {
            if !Task.isCancelled { phase = .nothingFound }
        }
    }

    @concurrent
    private static func decode(_ data: Data) async -> CGImage? {
        ImageTools.uprightImage(from: data)
    }

    @concurrent
    private static func recognize(_ image: CGImage, deck: Deck) async throws -> CardRecognizer.Result {
        try CardRecognizer(deck: deck).recognize(image)
    }
}
