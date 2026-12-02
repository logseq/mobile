#if os(iOS)
import AVFoundation
@preconcurrency import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ImageIO

struct LGQuickPhotoPicker: View {
    let onPhoto: (Data, String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: [PhotosPickerItem] = []
    @State private var showAllPhotos = false
    @State private var isImporting = false
    @State private var importError: String?
    @State private var pickerID = UUID()

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Button(role: .cancel) { dismiss() } label: {
                    Text("Cancel").frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                Spacer()
                if isImporting {
                    ProgressView()
                }
                Spacer()
                Button { showAllPhotos = true } label: {
                    Text("All Photos").frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .photosPicker(isPresented: $showAllPhotos, selection: $selection,
                              maxSelectionCount: 1, matching: .images)
            }
            .padding(.horizontal, 20)
            LGEmbeddedPhotos(importedIDs: [], compact: true) { results in
                guard let photo = results.first else { return }
                importPhoto { try await loadEmbeddedPhoto(photo) }
            }
                .id(pickerID)
                .frame(height: 104)
                .clipShape(.rect(cornerRadius: 14))
                .padding(.horizontal, 12)
        }
        .frame(maxHeight: .infinity)
        .disabled(isImporting)
        .interactiveDismissDisabled(isImporting)
        .onChange(of: selection) { _, items in
            guard let item = items.first else { return }
            importPhoto { try await item.loadImageForAttachment() }
        }
        .alert("Photo import failed", isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } }
        )) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }

    private func importPhoto(load: @escaping () async throws -> (Data, String)) {
        guard !isImporting else { return }
        isImporting = true
        Task {
            do {
                let (data, fileExtension) = try await load()
                try await onPhoto(data, fileExtension)
            } catch {
                selection = []
                pickerID = UUID()
                importError = error.localizedDescription
            }
            isImporting = false
        }
    }
}

struct LGMediaPanel: View {
    let initialService: LGAttachmentService
    let onPhotos: ([PhotosPickerItem]) -> Void
    let onCapture: (Data) -> Void
    let onPhotoData: (Data, String, String?) async throws -> String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.logseqDarkTheme) private var darkTheme
    @State private var mode: LGAttachmentService
    @State private var selection: [PhotosPickerItem] = []
    @State private var allPhotos = false
    @State private var importError: String?
    @State private var selectedPhotos: [PHPickerResult] = []
    @State private var importedPhotoIDs: Set<String> = []
    @State private var lastImportedAssetUuid: String?
    @State private var isImporting = false

    private var isDark: Bool { colorScheme == .dark }
    private var sheetBackground: Color {
        LogseqThemePolicy.sheetBackground(isDark: isDark, darkTheme: darkTheme)
    }

    init(initialService: LGAttachmentService,
         onPhotos: @escaping ([PhotosPickerItem]) -> Void,
         onCapture: @escaping (Data) -> Void,
         onPhotoData: @escaping (Data, String, String?) async throws -> String?) {
        self.initialService = initialService
        self.onPhotos = onPhotos
        self.onCapture = onCapture
        self.onPhotoData = onPhotoData
        _mode = State(initialValue: initialService)
    }

    var body: some View {
        VStack(spacing: 0) {
            if mode == .camera {
                LGInlineCamera { data in
                    onCapture(data)
                    dismiss()
                }
                    .overlay(alignment: .bottom) {
                        controls
                    }
            } else {
                LGEmbeddedPhotos(importedIDs: importedPhotoIDs) { results in
                    selectedPhotos = results.filter {
                        !importedPhotoIDs.contains($0.assetIdentifier ?? "")
                    }
                }
                .disabled(isImporting)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    controls.background(sheetBackground)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Photo import failed", isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } }
        )) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        .onChange(of: selection) { _, items in
            guard !items.isEmpty else { return }
            onPhotos(items)
            selection = []
            dismiss()
        }
    }

    private var controls: some View {
        HStack {
            Button { dismiss() } label: {
                controlIcon("chevron.left")
            }
            .accessibilityLabel("Back to Capture")
            Spacer()
            if mode == .photos {
                if selectedPhotos.isEmpty {
                    Button { allPhotos = true } label: {
                        Text("All Photos")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(sheetBackground)
                            .padding(.horizontal, 20)
                            .frame(height: 44)
                            .background(Color(uiColor: .label), in: Capsule())
                    }
                    .photosPicker(isPresented: $allPhotos, selection: $selection,
                                  maxSelectionCount: 20, selectionBehavior: .ordered,
                                  matching: .images)
                } else {
                    let foreground = Color.white
                    Button(action: addSelectedPhotos) {
                        HStack(spacing: 8) {
                            if isImporting { ProgressView().tint(foreground) }
                            Text(selectedPhotos.count == 1 ? "Add 1 item" : "Add \(selectedPhotos.count) items")
                                .font(.body.weight(.semibold))
                        }
                        .foregroundStyle(foreground)
                        .padding(.horizontal, 20)
                        .frame(height: 44)
                        .background(LogseqThemePolicy.accent, in: Capsule())
                    }
                    .disabled(isImporting)
                    .accessibilityIdentifier("media.add-selected")
                }
            }
            if mode == .camera || selectedPhotos.isEmpty {
                Menu {
                    Button("Camera", systemImage: "camera") { mode = .camera }
                    Button("Photos", systemImage: "photo.on.rectangle") { mode = .photos }
                } label: {
                    controlIcon("ellipsis")
                }
                .accessibilityLabel("Attachment source")
            }
        }
        .buttonStyle(.plain)
        .disabled(isImporting)
        .frame(height: mode == .camera ? 64 : 44)
        .padding(.horizontal, 20)
        .padding(.vertical, mode == .camera ? 20 : 12)
    }

    private func addSelectedPhotos() {
        guard !isImporting, !selectedPhotos.isEmpty else { return }
        isImporting = true
        let photos = selectedPhotos
        Task { @MainActor in
            for photo in photos {
                do {
                    let (data, fileExtension) = try await loadEmbeddedPhoto(photo)
                    lastImportedAssetUuid = try await onPhotoData(data, fileExtension, lastImportedAssetUuid)
                    if let id = photo.assetIdentifier { importedPhotoIDs.insert(id) }
                    selectedPhotos.removeAll { $0.assetIdentifier == photo.assetIdentifier }
                } catch {
                    importError = error.localizedDescription
                    isImporting = false
                    return
                }
            }
            isImporting = false
            dismiss()
        }
    }

    private func controlIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(mode == .camera ? Color.white : Color.primary)
            .frame(width: 44, height: 44)
            .background {
                Circle().fill(mode == .camera
                              ? Color.black.opacity(0.35)
                              : (isDark ? LogseqThemePolicy.darkPalette(darkTheme) : LogseqThemePolicy.light).surface)
            }
    }

}

@MainActor private func loadEmbeddedPhoto(_ photo: PHPickerResult) async throws -> (Data, String) {
    let provider = photo.itemProvider
    guard let type = provider.registeredTypeIdentifiers.compactMap(UTType.init)
        .first(where: { $0.conforms(to: .image) }) else {
        throw CocoaError(.fileReadUnknown)
    }
    let data: Data = try await withCheckedThrowingContinuation { continuation in
        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
            if let data { continuation.resume(returning: data) }
            else { continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
        }
    }
    let imageType = CGImageSourceCreateWithData(data as CFData, nil)
        .flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
    return (data, imageType?.preferredFilenameExtension ?? type.preferredFilenameExtension ?? "jpg")
}

// Isolate the embedded picker from the surrounding SwiftUI sheet's presentation traits.
private struct LGEmbeddedPhotos: UIViewControllerRepresentable {
    let importedIDs: Set<String>
    var compact = false
    let onSelection: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> Container {
        Container(compact: compact, onSelection: onSelection)
    }

    func updateUIViewController(_ controller: Container, context: Context) {
        controller.deselectImported(importedIDs)
    }

    final class Container: UIViewController, PHPickerViewControllerDelegate {
        let compact: Bool
        let onSelection: ([PHPickerResult]) -> Void
        private var picker: PHPickerViewController?
        private var importedIDs: Set<String> = []

        init(compact: Bool, onSelection: @escaping ([PHPickerResult]) -> Void) {
            self.compact = compact
            self.onSelection = onSelection
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func viewDidLoad() {
            super.viewDidLoad()
            var configuration = PHPickerConfiguration(photoLibrary: .shared())
            configuration.filter = .images
            configuration.selectionLimit = compact ? 1 : 20
            configuration.selection = compact ? .continuous : .continuousAndOrdered
            configuration.mode = compact ? .compact : .default
            configuration.edgesWithoutContentMargins = .all
            configuration.disabledCapabilities = [.selectionActions]
            let picker = PHPickerViewController(configuration: configuration)
            self.picker = picker
            picker.delegate = self
            addChild(picker)
            picker.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(picker.view)
            NSLayoutConstraint.activate([
                picker.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                picker.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                picker.view.topAnchor.constraint(equalTo: view.topAnchor),
                picker.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            picker.didMove(toParent: self)
            if !compact { picker.zoomIn() }
        }

        func deselectImported(_ identifiers: Set<String>) {
            let added = identifiers.subtracting(importedIDs)
            importedIDs = identifiers
            if !added.isEmpty { picker?.deselectAssets(withIdentifiers: Array(added)) }
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onSelection(results)
        }
    }
}

// All capture configuration and start/stop operations are serialized off the main thread.
private final class LGCameraSession: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.logseq.logseq.capture")
    private let output = AVCapturePhotoOutput()
    private var configured = false
    private var capturing = false
    var onPhoto: (@MainActor @Sendable (Data?, String?) -> Void)?

    func start(completion: @escaping @MainActor @Sendable (String?) -> Void) {
        queue.async {
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera,
                                                           for: .video, position: .back),
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input), self.session.canAddOutput(self.output) else {
                    self.session.commitConfiguration()
                    Task { @MainActor in completion("Camera is unavailable.") }
                    return
                }
                self.session.addInput(input)
                self.session.addOutput(self.output)
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            Task { @MainActor in completion(nil) }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func capture() {
        queue.async {
            guard self.session.isRunning, !self.capturing else { return }
            self.capturing = true
            if let connection = self.output.connection(with: .video),
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            self.output.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let message = error?.localizedDescription ?? (data == nil ? "Unable to capture photo." : nil)
        Task { @MainActor in self.onPhoto?(data, message) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        queue.async { self.capturing = false }
        if let error {
            Task { @MainActor in self.onPhoto?(nil, error.localizedDescription) }
        }
    }
}

struct LGJournalShortcutCamera: View {
    let graph: LogseqJournalShortcutCapture.Graph
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var saveFailed = false
    @State private var photo: Data?
    @State private var title = "Photo-\(UUID().uuidString).jpg"

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if saving {
                ProgressView("Saving photo…")
                    .tint(.white)
            } else if photo == nil {
                LGInlineCamera(reportsErrorsInline: true) { data in
                    photo = data
                    save()
                }
            }
        }
        .safeAreaInset(edge: .top) {
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(saving)
                Spacer()
                Text(graph.name)
                    .font(.headline)
                    .lineLimit(1)
            }
            .padding()
            .background(.black)
        }
        .foregroundStyle(.white)
        .tint(.white)
        .alert("Could not save photo", isPresented: $saveFailed) {
            Button("Try Again") { save() }
            Button("Discard", role: .destructive) { dismiss() }
        } message: {
            Text("Check that the selected graph is downloaded and unlocked.")
        }
    }

    private func save() {
        guard let photo, !saving else { return }
        saving = true
        Task {
            let saved = await LogseqJournalShortcutCapture.capturePhoto(
                photo, title: title, contentType: "image/jpeg", graphID: graph.id
            )
            if saved {
                dismiss()
            } else {
                saving = false
                saveFailed = true
            }
        }
    }
}

private struct LGInlineCamera: View {
    var reportsErrorsInline = false
    let onCapture: (Data) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var camera = LGCameraSession()
    @State private var errorMessage: String?
    @State private var permissionDenied = false
    @State private var visible = false
    @State private var ready = false
    @State private var capturing = false

    var body: some View {
        ZStack(alignment: .bottom) {
            LGCameraPreview(session: camera.session)
                .background(.black)
                .clipped()
            if permissionDenied {
                VStack(spacing: 12) {
                    Text("Allow camera access in Settings to take photos.").multilineTextAlignment(.center)
                    Button("Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                .padding(24)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if reportsErrorsInline, let errorMessage {
                Text(errorMessage)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button {
                capturing = true
                camera.capture()
            } label: {
                Circle().fill(.white)
                    .padding(5)
                    .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 2))
                    .frame(width: 64, height: 64)
            }
            .accessibilityLabel("Take photo")
            .disabled(!ready || capturing)
            .opacity(ready && !capturing ? 1 : 0.5)
            .padding(.bottom, 20)
        }
        .onChange(of: errorMessage) { _, message in
            guard let message else { return }
            if reportsErrorsInline {
                logger.debug(message)
            } else {
                logger.error(message)
            }
        }
        .task { visible = true; await start() }
        .onDisappear { visible = false; camera.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await start() }
            } else {
                ready = false
                camera.stop()
            }
        }
    }

    private func start() async {
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        guard visible, scenePhase == .active, !Task.isCancelled else { return }
        permissionDenied = !allowed
        guard allowed else {
            errorMessage = "Allow camera access in Settings to take photos."
            return
        }
        let busy = $capturing
        let failure = $errorMessage
        let visible = $visible
        let capture = onCapture
        camera.onPhoto = { data, message in
            guard visible.wrappedValue else { return }
            busy.wrappedValue = false
            failure.wrappedValue = message
            if let data { capture(data) }
        }
        camera.start { message in
            errorMessage = message
            ready = message == nil
        }
    }
}

private struct LGCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let connection = previewLayer.connection,
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
#endif
