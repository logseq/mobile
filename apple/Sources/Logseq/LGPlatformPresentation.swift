import Observation
import SwiftUI
import LogseqModel

import PhotosUI
import UniformTypeIdentifiers
#if os(iOS)
import AVKit
import Combine
import ObjectiveC
import QuickLook
import UIKit
#endif

public enum LGAttachmentService: String, CaseIterable, Sendable {
    case files
    case camera
    case photos
    case audio
    #if os(iOS)
    case quickPhotos = "quick-photos"
    #endif
}

extension PhotosPickerItem {
    func loadImageForAttachment() async throws -> (Data, String) {
        guard let data = try await loadTransferable(type: Data.self) else {
            throw CocoaError(.fileReadUnknown)
        }
        return (data, supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
    }
}

struct LGAttachmentRequest {
    let id: UUID
    let targetBlockID: String?
}

@MainActor
@Observable
public final class LGPlatformPresentationCoordinator {
    public var journalCalendarPresented = false
    public var graphDownloadProgress: LogseqGraphDownloadProgress?
    public private(set) var attachmentService: LGAttachmentService?
    public private(set) var attachmentTargetBlockID: String?
    public private(set) var attachmentRequestID = UUID()

    var attachmentRequest: LGAttachmentRequest {
        LGAttachmentRequest(id: attachmentRequestID, targetBlockID: attachmentTargetBlockID)
    }
    public private(set) var pendingDeletionBlockIDs: [String] = []

    public init() {
    }

    @discardableResult
    public func presentJournalCalendar() -> Bool {
        journalCalendarPresented = true
        return true
    }

    @discardableResult
    public func presentAttachment(
        _ rawValue: String,
        targetBlockID: String? = nil
    ) -> Bool {
        guard let service = LGAttachmentService(rawValue: rawValue) else {
            return false
        }
        attachmentRequestID = UUID()
        attachmentService = service
        attachmentTargetBlockID = targetBlockID
        return true
    }

    public func dismissAttachment(requestID: UUID? = nil) {
        guard requestID == nil || requestID == attachmentRequestID else { return }
        attachmentService = nil
    }

    public func completeAttachment(requestID: UUID? = nil) {
        guard requestID == nil || requestID == attachmentRequestID else { return }
        attachmentService = nil
        attachmentTargetBlockID = nil
    }

    public func confirmDeletion(of blockIDs: [String]) {
        pendingDeletionBlockIDs = blockIDs
    }

    public func dismissDeletion() {
        pendingDeletionBlockIDs = []
    }

    #if os(iOS)
    private static var videoFailureObservationKey: UInt8 = 0
    private(set) var taskDateSheet: LGTaskDateSheetRequest?
    var appleRemindersRequest: AppleRemindersRequest?
    var shortcutCameraGraph: LogseqJournalShortcutCapture.Graph?

    func presentTaskDateSheet(_ request: LGTaskDateSheetRequest) {
        // Patches may disable animation while applying model changes. Let the
        // persistent sheet host use the system presentation transaction.
        withTransaction(Transaction()) { taskDateSheet = request }
    }

    func dismissTaskDateSheet(_ request: LGTaskDateSheetRequest) {
        guard taskDateSheet === request else { return }
        withTransaction(Transaction()) { taskDateSheet = nil }
    }

    func taskDateSheetDismissedByUser() {
        guard let request = taskDateSheet else { return }
        dismissTaskDateSheet(request)
        try? request.context.emit(name: "dismiss", values: [:])
    }

    @discardableResult
    public func presentPageShare(_ payload: LGPageSharePayload) -> Bool {
        return presentShareSheet(
            NodeSharePayload(
                text: payload.text,
                localAssetPaths: payload.localAssetPaths
            ).items
        )
    }

    @discardableResult
    public func presentFile(_ url: URL, onDismiss: (() -> Void)? = nil) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return presentShareSheet([url], onDismiss: onDismiss)
    }

    static func playVideo(_ url: URL) -> Bool {
        guard let presenter = topmostPresenter(), !presenter.isBeingDismissed else { return false }
        if presenter is AVPlayerViewController { return true }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        let controller = AVPlayerViewController()
        controller.player = player
        controller.modalPresentationStyle = .fullScreen
        presenter.present(controller, animated: true) {
            observeVideoFailure(item, in: controller)
            player.play()
        }
        return true
    }

    private static func observeVideoFailure(_ item: AVPlayerItem, in controller: AVPlayerViewController) {
        let failedStatus = item.publisher(for: \.status, options: [.initial, .new])
            .filter { $0 == .failed }
            .map { _ in () }
        let failedToFinish = NotificationCenter.default
            .publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .map { _ in () }
        let observation = failedStatus.merge(with: failedToFinish)
            .prefix(1)
            .receive(on: DispatchQueue.main)
            .sink { [weak controller] in
                guard let controller, let presenter = controller.presentingViewController,
                      !controller.isBeingDismissed, presenter.presentedViewController === controller else { return }
                controller.player?.pause()
                presenter.dismiss(animated: true) {
                    guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
                    let alert = UIAlertController(title: String(localized: "Unable to play this video", bundle: .module),
                                                  message: nil, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: String(localized: "OK", bundle: .module), style: .cancel))
                    presenter.present(alert, animated: true)
                }
            }
        // The native player owns the observation until its presentation ends.
        objc_setAssociatedObject(controller, &videoFailureObservationKey, observation, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// Presents the activity sheet on the topmost presented controller so it
    /// can appear above an already-presented LUI sheet (e.g. Settings); a
    /// root-level `.sheet` would queue behind it with no visible feedback.
    private func presentShareSheet(_ items: [Any], onDismiss: (() -> Void)? = nil) -> Bool {
        guard let presenter = Self.topmostPresenter() else { return false }
        let controller = UIActivityViewController(
            activityItems: items,
            applicationActivities: nil
        )
        if let onDismiss {
            controller.completionWithItemsHandler = { _, _, _, _ in onDismiss() }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 0,
                height: 0
            )
        }
        presenter.present(controller, animated: true)
        return true
    }

    private static func topmostPresenter() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        let root = windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? windows.first?.rootViewController
        var top = root
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    #endif
}

#if os(iOS)
extension EnvironmentValues {
    @Entry var lgPlatformPresentation: LGPlatformPresentationCoordinator? = nil
}
#endif

#if os(iOS)
private struct LGSheetSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.logseqDarkTheme) private var darkTheme

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        let background = LogseqThemePolicy.sheetBackground(isDark: dark, darkTheme: darkTheme)
        content
            .background(background.ignoresSafeArea())
            .presentationBackground(background)
            .tint(LogseqThemePolicy.accent)
    }
}

private extension View {
    func lgCalendarSheet() -> some View {
        modifier(LGSheetSurface())
            .presentationDetents([.height(460)])
    }
}

struct LGJournalCalendar: View {
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var selected = false

    var body: some View {
        NavigationStack {
            DatePicker("Choose a date", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(.horizontal, 16)
                .accessibilityIdentifier("picker.journal-date")
                .onChange(of: date) { _, value in select(value) }
                .navigationTitle("Go to journal")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .foregroundStyle(.primary)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Today") { select(Date()) }
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("button.journal-calendar.today")
                    }
                }
        }
    }

    private func select(_ date: Date) {
        guard !selected else { return }
        selected = true
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        onSelect(parts.year! * 10000 + parts.month! * 100 + parts.day!)
    }
}
#endif

struct LGPlatformPresentationHost: ViewModifier {
    @Bindable var coordinator: LGPlatformPresentationCoordinator
    let confirmOutlinerDelete: @MainActor () -> Void
    let stageAsset: @MainActor (String) throws -> Void
    var saveOutlinerAsset: (@MainActor (String) async -> Bool)? = nil
    var openJournal: @MainActor (Int) async throws -> Void = { _ in }

    @State private var selectedPhotoItems: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        let request = coordinator.attachmentRequest
        return content
            .fileImporter(
                isPresented: presentationBinding(for: .files),
                allowedContentTypes: [.image, .audio, .data],
                allowsMultipleSelection: true,
                onCompletion: { importFiles($0, request: request) }
            )
            #if !os(iOS)
            .photosPicker(
                isPresented: presentationBinding(for: .photos),
                selection: $selectedPhotoItems,
                maxSelectionCount: 20,
                matching: .images
            )
            .onChange(of: selectedPhotoItems) { _, items in
                importPhotos(items)
            }
            #endif
            .background {
                Color.clear
                    .alert(deletionTitle, isPresented: deletionBinding) {
                        Button("Delete", role: .destructive) {
                            confirmOutlinerDelete()
                            coordinator.dismissDeletion()
                        }
                        Button("Cancel", role: .cancel) {
                            coordinator.dismissDeletion()
                        }
                    } message: {
                        Text("This deletes the block and all of its children. Pages use Recycle instead.")
                    }
                    .tint(.primary)
            }
            #if os(iOS)
            .environment(\.lgPlatformPresentation, coordinator)
            .onChange(of: presentationKind, initial: true) { _, kind in
                LogseqCrashReporting.presentation(.platform, kind: kind)
            }
            .sheet(item: Binding(
                get: { coordinator.graphDownloadProgress },
                set: { _ in }
            )) { _ in
                GraphDownloadProgressView(coordinator: coordinator)
                    .modifier(LGSheetSurface())
                    .presentationDetents([.height(260)])
                    .interactiveDismissDisabled()
            }
            .sheet(isPresented: $coordinator.journalCalendarPresented) {
                LGJournalCalendar { day in
                    coordinator.journalCalendarPresented = false
                    Task {
                        do { try await openJournal(day) }
                        catch { logger.error("Could not open journal: \(error.localizedDescription)") }
                    }
                }
                .lgCalendarSheet()
            }
            .fullScreenCover(item: $coordinator.shortcutCameraGraph) { graph in
                LGJournalShortcutCamera(graph: graph)
            }
            .sheet(item: Binding(
                get: { coordinator.taskDateSheet },
                set: { if $0 == nil { coordinator.taskDateSheetDismissedByUser() } }
            )) { request in
                LGTaskDateSheet(request: request)
                    .modifier(LGSheetSurface())
                    .presentationDetents([.custom(LGTaskDateSheetDetent.self)])
                    .presentationContentInteraction(.scrolls)
            }
            .sheet(isPresented: mediaPanelBinding) {
                let request = coordinator.attachmentRequest
                let target = request.targetBlockID
                VStack(spacing: 0) {
                    LGMediaPanel(initialService: coordinator.attachmentService ?? .photos) { items in
                        importPhotos(items, closeWhenFinished: false, request: request)
                    } onCapture: { data in
                        importCapturedData(data, targetBlockID: target)
                    } onPhotoData: { data, fileExtension, previousAssetUuid in
                        try await importPhoto(data, fileExtension: fileExtension, targetBlockID: target,
                                              afterAssetUuid: previousAssetUuid)
                    }
                }
                .modifier(LGSheetSurface())
                .presentationDetents([.fraction(0.58), .large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(32)
            }
            .sheet(isPresented: presentationBinding(for: .quickPhotos)) {
                LGQuickPhotoPicker { data, fileExtension in
                    try await importPhoto(data, fileExtension: fileExtension, targetBlockID: request.targetBlockID)
                    coordinator.completeAttachment(requestID: request.id)
                }
                .id(request.id)
                .modifier(LGSheetSurface())
                .presentationDetents([.height(164)])
                .presentationDragIndicator(.hidden)
            }
            .sheet(isPresented: presentationBinding(for: .audio)) {
                AudioRecorderSheet(
                    targetBlockID: request.targetBlockID
                ) { asset, targetBlockID, transcript in
                    try addImportedAsset(LGImportedAsset(
                        title: asset.title, assetType: AudioRecordingPolicy.fileExtension,
                        size: asset.size, checksum: asset.checksum, path: asset.path
                    ), targetBlockID: targetBlockID, transcript: transcript)
                    coordinator.completeAttachment(requestID: request.id)
                }
                .id(request.id)
                .modifier(LGSheetSurface())
            }
            #endif
    }

    #if os(iOS)
    private var presentationKind: LogseqCrashReporting.PresentationKind? {
        if coordinator.journalCalendarPresented { return .calendar }
        if coordinator.graphDownloadProgress != nil { return .graphDownload }
        if coordinator.taskDateSheet != nil { return .taskDate }
        if coordinator.attachmentService != nil { return .attachment }
        if coordinator.shortcutCameraGraph != nil { return .shortcutCamera }
        if !coordinator.pendingDeletionBlockIDs.isEmpty { return .deleteBlock }
        return nil
    }
    #endif

    var mediaPanelBinding: Binding<Bool> {
        let request = coordinator.attachmentRequest
        return Binding(
            get: {
                coordinator.attachmentRequestID == request.id &&
                    (coordinator.attachmentService == .camera || coordinator.attachmentService == .photos)
            },
            set: { shown in
                if !shown, coordinator.attachmentService == .camera || coordinator.attachmentService == .photos {
                    coordinator.completeAttachment(requestID: request.id)
                }
            }
        )
    }

    func presentationBinding(for service: LGAttachmentService) -> Binding<Bool> {
        let request = coordinator.attachmentRequest
        return Binding(
            get: { coordinator.attachmentRequestID == request.id && coordinator.attachmentService == service },
            set: { shown in
                if !shown, coordinator.attachmentService == service {
                    coordinator.dismissAttachment(requestID: request.id)
                }
            }
        )
    }

    private var deletionBinding: Binding<Bool> {
        Binding(
            get: { !coordinator.pendingDeletionBlockIDs.isEmpty },
            set: { presented in
                if !presented {
                    coordinator.dismissDeletion()
                }
            }
        )
    }


    private var deletionTitle: String {
        coordinator.pendingDeletionBlockIDs.count > 1 ? "Delete blocks?" : "Delete block?"
    }

    func importFiles(_ result: Result<[URL], Error>, request: LGAttachmentRequest? = nil) {
        let request = request ?? coordinator.attachmentRequest
        guard case .success(let urls) = result else {
            coordinator.completeAttachment(requestID: request.id)
            return
        }
        Task {
            var previousAssetUuid: String?
            for url in urls {
                do {
                    let asset = try await LGAssetImporter.persist(url)
                    previousAssetUuid = try await importAttachment(asset,
                        targetBlockID: request.targetBlockID, afterAssetUuid: previousAssetUuid)
                } catch {
                    logger.error("Asset import failed: \(String(describing: error))")
                }
            }
            coordinator.completeAttachment(requestID: request.id)
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem], closeWhenFinished: Bool = true,
                              request: LGAttachmentRequest? = nil) {
        guard !items.isEmpty else { return }
        selectedPhotoItems = []
        let request = request ?? coordinator.attachmentRequest
        Task {
            var previousAssetUuid: String?
            for item in items {
                do {
                    let (data, fileExtension) = try await item.loadImageForAttachment()
                    previousAssetUuid = try await importPhoto(data, fileExtension: fileExtension,
                        targetBlockID: request.targetBlockID, afterAssetUuid: previousAssetUuid)
                } catch {
                    logger.error("Photo import failed: \(String(describing: error))")
                }
            }
            if closeWhenFinished { coordinator.completeAttachment(requestID: request.id) }
        }
    }

    @discardableResult
    private func importPhoto(_ data: Data, fileExtension: String, targetBlockID: String?,
                             afterAssetUuid: String? = nil) async throws -> String? {
        let title = "Photo-\(UUID().uuidString).\(fileExtension)"
        let asset = try await LGAssetImporter.persist(data: data, title: title)
        return try await importAttachment(asset, targetBlockID: targetBlockID, afterAssetUuid: afterAssetUuid)
    }

    #if os(iOS)
    private func importCapturedData(_ data: Data, targetBlockID: String?) {
        Task {
            do {
                _ = try await importAttachment(
                    try await LGAssetImporter.persist(data: data, title: "Camera-\(UUID().uuidString).jpg"),
                    targetBlockID: targetBlockID
                )
            } catch {
                logger.error("Camera import failed: \(String(describing: error))")
            }
        }
    }
    #endif

    private func importAttachment(_ asset: LGImportedAsset, targetBlockID: String?, afterAssetUuid: String? = nil)
        async throws -> String? {
        guard let targetBlockID, let saveOutlinerAsset else {
            try addImportedAsset(asset, targetBlockID: targetBlockID)
            return nil
        }
        let payload = LGStagedAssetPayload(asset, targetBlockID: targetBlockID, insertAfterTarget: true,
                                           afterAssetUuid: afterAssetUuid)
        defer { try? FileManager.default.removeItem(atPath: asset.path) }
        let data = try JSONEncoder().encode(payload)
        guard await saveOutlinerAsset(String(decoding: data, as: UTF8.self)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return payload.uuid
    }

    private func addImportedAsset(_ asset: LGImportedAsset, targetBlockID: String? = nil, transcript: String? = nil) throws {
        let draft = try LGAssetImporter.moveToDraftStorage(asset)
        let payload = LGStagedAssetPayload(draft, targetBlockID: targetBlockID, transcript: transcript)
        let data = try JSONEncoder().encode(payload)
        try stageAsset(String(decoding: data, as: UTF8.self))
    }
}
