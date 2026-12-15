import Foundation
import LogseqModel
import LUIAppleBackend
import Observation
import SwiftUI
#if os(iOS)
import UIKit
import QuickLook
#endif

@MainActor
enum LGExtensionRegistry {
    static func makeRegistry() throws -> LUIAppleExtensionRegistry {
        let registry = LUIAppleExtensionRegistry()
        try LGUIStateTweak.register(in: registry)
        try LGLiquidGlassTweak.register(in: registry)
        try LGBottomChromeSwitch.register(in: registry)
        try LGBottomTabStrip.register(in: registry)
        try LGNavigationExtension.register(in: registry)
        try LGPDFWorkspaceExtension.register(in: registry)
        try LGPropertyExtension.register(in: registry)
        try LGSearchPresentationExtension.register(in: registry)
        try NodeIconExtension.register(in: registry)
        try LGOutlinerEditorExtension.register(in: registry)
        try LGRichBlockExtension.register(
            in: registry,
            playback: LGYouTubePlaybackState()
        )
        try OutlinerRowExtension.register(in: registry, playback: LGYouTubePlaybackState())
        #if os(iOS)
        try LGBackgroundRefreshControl.register(in: registry)
        try LGComposerAttachmentRemove.register(in: registry)
        try LGComposerInput.register(in: registry)
        try LGComposerReferenceButton.register(in: registry)
        try OutlinerSelectionToolbar.register(in: registry)
        try LGReactionPickerExtension.register(in: registry)
        #endif
        return registry
    }
}

@MainActor
@Observable
final class LGYouTubePlaybackState {
    var starts: [String: Int] = [:]
}

struct OutlinerDropIndicator: View {
    let destination: OutlinerDropDestination?

    var body: some View {
        Canvas { context, size in
            guard let destination else { return }
            let placement = destination.placement
            let parentX = min(size.width, destination.leadingInset + OutlinerLayoutMetrics.rootBulletCenterX)
            let y: CGFloat = placement == .before ? 1 : max(1, size.height - 1)
            let x = placement == .inside ? min(size.width, parentX + OutlinerLayoutMetrics.indentation) : parentX
            var line = Path()
            if placement == .inside {
                line.move(to: CGPoint(x: parentX, y: max(1, y - 12)))
                line.addLine(to: CGPoint(x: parentX, y: y))
                line.addLine(to: CGPoint(x: x, y: y))
            } else { line.move(to: CGPoint(x: x, y: y)) }
            line.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(line, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(.accentColor))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor
private enum LGRichBlockExtension {
    static let identifier = "outliner-block-content"
    static let fingerprint = "lui-extension-v1|22:outliner-block-content|profiles:android/kotlin,ios/swiftui|standard-children:0|children:|properties:10:asset-type:string:required:none,10:local-path:string:required:none,11:interaction:string:optional:none,11:markup-json:string:required:none,11:row-actions:string:optional:none,12:is-completed:bool:required:none,18:show-code-language:bool:optional:none,18:youtube-target-url:string:required:none,5:title:string:required:none,8:block-id:string:required:none,8:is-asset:bool:required:none|events:10:drag-start[4:uuid:string:required],10:set-status[4:uuid:string:required,5:count:int:required],11:menu-action[7:payload:string:required],16:toggle-selection[4:uuid:string:required],4:drop[4:uuid:string:required,9:placement:string:required],4:edit[4:uuid:string:required],9:open-node[4:uuid:string:required]"

    static func register(
        in registry: LUIAppleExtensionRegistry,
        playback: LGYouTubePlaybackState
    ) throws {
        try registry.register(
            LUIAppleExtension(
                identifier: identifier,
                fingerprint: fingerprint,
                properties: [
                    .init(name: "title", kind: .string, isRequired: true),
                    .init(name: "block-id", kind: .string, isRequired: true),
                    .init(name: "markup-json", kind: .string, isRequired: true),
                    .init(name: "youtube-target-url", kind: .string, isRequired: true),
                    .init(name: "is-asset", kind: .bool, isRequired: true),
                    .init(name: "is-completed", kind: .bool, isRequired: true),
                    .init(name: "show-code-language", kind: .bool, isRequired: false),
                    .init(name: "asset-type", kind: .string, isRequired: true),
                    .init(name: "local-path", kind: .string, isRequired: true),
                    .init(name: "row-actions", kind: .string),
                    .init(name: "interaction", kind: .string),
                ],
                events: [
                    .init(name: "drag-start", fields: [
                        .init(name: "uuid", kind: .string, isRequired: true),
                    ]),
                    .init(name: "toggle-selection", fields: [
                        .init(name: "uuid", kind: .string, isRequired: true),
                    ]),
                    .init(name: "menu-action", fields: [.init(name: "payload", kind: .string, isRequired: true)]),
                    .init(name: "set-status", fields: [
                        .init(name: "uuid", kind: .string, isRequired: true),
                        .init(name: "count", kind: .int, isRequired: true),
                    ]),
                    .init(name: "drop", fields: [
                        .init(name: "uuid", kind: .string, isRequired: true),
                        .init(name: "placement", kind: .string, isRequired: true),
                    ]),
                    .init(name: "edit", fields: [
                        .init(name: "uuid", kind: .string, isRequired: true),
                    ]),
                    .init(name: "open-node", fields: [
                        .init(name: "uuid", kind: .string, isRequired: true),
                    ]),
                ]
            ) { context in
                AnyView(LGRichBlock(context: context, playback: playback))
            }
        )
    }
}

@MainActor
private struct LGRichBlock: View {
    let context: LUIAppleExtensionViewContext
    let playback: LGYouTubePlaybackState
    @Environment(\.lgPropertyValue) private var propertyValue
    private var interaction: String { stringProperty("interaction") }
    private var isPreview: Bool { interaction == "preview" }

    var body: some View {
        if isPreview {
            content.lineLimit(5).allowsHitTesting(false).accessibilityHidden(true)
        } else {
            content
        }
    }

    private var content: some View {
        Group {
            if boolProperty("is-asset") {
                LGAssetPreview(
                    uuid: blockID,
                    title: stringProperty("title"),
                    assetType: stringProperty("asset-type"),
                    localPath: stringProperty("local-path"),
                    allowsInteraction: { context.isUserInteractionEnabled && !isPreview }
                )
            } else {
                OutlinerMixedRichMarkupContent(
                    nodes: markupNodes,
                    fallback: stringProperty("title"),
                    youtubePlaybackStarts: playback.starts,
                    onSeekYouTube: { url, seconds in
                        playback.starts[url] = seconds
                    },
                    allowsLinkInteraction: { context.isUserInteractionEnabled && !isPreview },
                    onOpenMarkupLink: { link in
                        switch link {
                        case .node(let uuid):
                            emitOpenNode(uuid)
                        }
                    },
                    onEdit: editAction
                )
                .padding(.vertical, titleVerticalInset)
                .environment(\.lgShowCodeLanguage, {
                    if case let .bool(value) = context.property("show-code-language") { return value }
                    return true
                }())
            }
        }
        .font(propertyValue ? .callout : .body)
        .frame(
            maxWidth: .infinity,
            minHeight: boolProperty("is-asset") ? nil : OutlinerLayoutMetrics.titleLineHeight,
            alignment: .leading
        )
        .fixedSize(horizontal: false, vertical: true)
        .strikethrough(boolProperty("is-completed"))
        .foregroundStyle(boolProperty("is-completed") ? .secondary : .primary)
    }

    private var blockID: String {
        stringProperty("block-id")
    }

    private var editAction: (() -> Void)? {
        guard interaction.isEmpty else { return nil }
        return { emitEdit() }
    }

    private var titleVerticalInset: CGFloat {
        #if os(iOS)
        // Use the editor's font metrics for every line count, including wrapped text.
        OutlinerNativeTextLayoutPolicy.verticalInset(
            fontLineHeight: UIFont.preferredFont(forTextStyle: .body).lineHeight,
            minimumLineHeight: OutlinerLayoutMetrics.titleLineHeight
        )
        #else
        0
        #endif
    }

    private func boolProperty(_ name: String) -> Bool {
        guard case let .bool(value) = context.property(name) else { return false }
        return value
    }

    private var markupNodes: [LogseqMarkupNode] {
        let data = Data(stringProperty("markup-json").utf8)
        return (try? JSONDecoder().decode([LogseqMarkupNode].self, from: data)) ?? []
    }

    private var androidContentHandlesTouches: Bool {
        boolProperty("is-asset")
            || OutlinerMarkupInteractionPolicy.hasInteractiveContent(markupNodes)
    }

    private func stringProperty(_ name: String) -> String {
        guard case let .string(value) = context.property(name) else { return "" }
        return value
    }

    private func emitOpenNode(_ uuid: String) {
        guard context.isUserInteractionEnabled else { return }
        do {
            try context.emit(name: "open-node", values: ["uuid": .string(uuid)])
        } catch {
            logger.error("Could not emit rich block event: \(String(describing: error))")
        }
    }

    private func emitEdit() {
        guard context.isUserInteractionEnabled else { return }
        do {
            try context.emit(name: "edit", values: ["uuid": .string(blockID)])
        } catch {
            logger.error("Could not emit rich block event: \(String(describing: error))")
        }
    }
}

@MainActor
enum LGAssetPreviewPolicy {
    static func usesInlineAudioPlayer(assetType: String, localPath: String) -> Bool {
        !localPath.isEmpty
            && AssetPresentationPolicy.kind(
                assetType: assetType,
                localPath: localPath
            ) == .audio
    }
}

@MainActor
struct LGAssetPreview: View {
    let uuid: String
    let title: String
    let assetType: String
    let localPath: String
    var imageDimensions: LGImageDimensions? = nil
    var allowsInteraction: () -> Bool = { true }
    var selectBlock: (() -> Void)?
    var selectionLabel: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.luiSemanticColors) private var semanticColors
    @Environment(\.lgImagePreviews) private var imagePreviews
    @Environment(\.lgOpenPDF) private var openPDF
    @State private var downloadedURL: URL?
    @State private var downloadError: String?
    @State private var retry = 0
    @State private var isLoadingFile = false
    @State private var filePreviewURL: URL?

    var body: some View {
        #if os(iOS)
        if kind == .image {
            Group {
                if let url = downloadedURL ?? LocalAssetPath.resolve(localPath, title: title, assetType: assetType) {
                    Button {
                        guard allowsInteraction() else { return }
                        if let selectBlock { selectBlock(); return }
                        Task { await imagePreviews?.present(uuid: uuid, fallback: url) }
                    } label: {
                        LGInlineImage(url: url, dimensions: imageDimensions)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(selectionLabel.map(Text.init(verbatim:)) ?? Text("Preview image"))
                    .accessibilityIdentifier("image.open." + uuid)
                } else if let downloadError {
                    LGInlineImage.placeholder(size: imageDimensions?.previewSize, fitsContent: true) {
                        Button {
                            guard allowsInteraction() else { return }
                            if let selectBlock { selectBlock() } else { retry += 1 }
                        } label: {
                            SwiftUI.Label("Retry image", systemImage: "arrow.clockwise")
                                .multilineTextAlignment(.center)
                        }
                        .accessibilityLabel(selectionLabel.map(Text.init(verbatim:)) ?? Text("Retry image"))
                        .accessibilityHint(downloadError)
                    }
                } else {
                    LGInlineImage.placeholder(size: imageDimensions?.previewSize) { ProgressView() }
                }
            }
            .task(id: "\(uuid):\(retry)") {
                guard LocalAssetPath.resolve(localPath, title: title, assetType: assetType) == nil else { return }
                downloadError = nil
                do {
                    let url = try await LGGraphAssetLoader.load(uuid: uuid, assetType: assetType)
                    try Task.checkCancellation()
                    downloadedURL = url
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    downloadError = error.localizedDescription
                }
            }
        } else if kind == .video {
            LGVideoAssetPreview(uuid: uuid, title: title, assetType: assetType, localPath: localPath,
                                allowsInteraction: allowsInteraction, selectBlock: selectBlock,
                                selectionLabel: selectionLabel)
        } else if LGAssetPreviewPolicy.usesInlineAudioPlayer(
            assetType: assetType,
            localPath: localPath
        ), let url = LocalAssetPath.resolve(
            localPath,
            title: title,
            assetType: assetType
        ) {
            let audio = VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: title.isEmpty ? "Untitled file" : title)
                    .font(.body)
                    .fontWeight(.medium)
                    .lineLimit(3)
                AssetAudioPlayer(path: url.path)
                    .frame(height: 44)
            }
            if let selectBlock {
                Button {
                    if allowsInteraction() { selectBlock() }
                } label: {
                    audio.allowsHitTesting(false)
                }
                .buttonStyle(.plain)
            } else {
                audio
            }
        } else {
            filePreview
        }
        #else
        fileSummary
            .accessibilityIdentifier("asset.preview.file")
        #endif
    }

    private var kind: AssetPresentationKind {
        AssetPresentationPolicy.kind(assetType: assetType, localPath: localPath.isEmpty ? title : localPath)
    }

    private var isPDF: Bool {
        AssetPresentationPolicy.isPDF(assetType: assetType, path: localPath.isEmpty ? title : localPath)
    }

    #if os(iOS)
    private var filePreview: some View {
        Button {
            guard allowsInteraction() else { return }
            if let selectBlock { selectBlock(); return }
            downloadError = nil
            isLoadingFile = true
        } label: {
            HStack(alignment: isPDF ? .top : .center) {
                fileSummary
                if isLoadingFile { ProgressView() }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLoadingFile)
        .accessibilityIdentifier("asset.preview.file")
        .quickLookPreview($filePreviewURL)
        .alert("Unable to open file", isPresented: Binding(
            get: { downloadError != nil },
            set: { if !$0 { downloadError = nil } }
        )) {
            Button("OK", role: .cancel) { downloadError = nil }
        } message: {
            Text(downloadError ?? "")
        }
        .task(id: isLoadingFile) {
            guard isLoadingFile else { return }
            defer { isLoadingFile = false }
            do {
                let url: URL
                if let local = LocalAssetPath.resolve(localPath, title: title, assetType: assetType) {
                    url = local
                } else {
                    url = try await LGGraphAssetLoader.load(uuid: uuid, assetType: assetType, feedbackTitle: title)
                }
                try Task.checkCancellation()
                guard allowsInteraction() else { return }
                if AssetPresentationPolicy.isPDF(assetType: assetType, path: url.path),
                   let openPDF {
                    openPDF(uuid, title, url)
                } else { filePreviewURL = url }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                downloadError = error.localizedDescription
            }
        }
    }
    #endif

    private var fileSummary: some View {
        HStack(spacing: 8) {
            if !isPDF {
                IconImage(name: kind == .audio ? "audio" : "paperclip")
                    .frame(width: 18, height: 18)
            }
            let label = Text(verbatim: title.isEmpty ? "Untitled file" : title)
                .font(.body)
                .fontWeight(.medium)
                .lineLimit(3)
            if isPDF {
                label.foregroundStyle(semanticColors["link"] ?? LogseqThemePolicy.linkColor(isDark: colorScheme == .dark))
            } else {
                label
            }
        }
        #if os(iOS)
        .padding(.vertical, isPDF ? OutlinerNativeTextLayoutPolicy.verticalInset(
            fontLineHeight: UIFont.preferredFont(forTextStyle: .body).lineHeight,
            minimumLineHeight: OutlinerLayoutMetrics.titleLineHeight
        ) : 0)
        #endif
    }
}
