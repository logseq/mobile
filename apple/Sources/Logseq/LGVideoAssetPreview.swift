#if os(iOS)
import AVFoundation
import SwiftUI

@MainActor
struct LGVideoAssetPreview: View {
    let uuid: String
    let title: String
    let assetType: String
    let localPath: String
    let allowsInteraction: () -> Bool
    let selectBlock: (() -> Void)?
    let selectionLabel: String?

    @State private var videoURL: URL?
    @State private var thumbnail: CGImage?
    @State private var failed = false
    @State private var showingPlayer = false
    @State private var retry = 0

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Button {
            guard allowsInteraction() else { return }
            if let selectBlock { selectBlock() }
            else if failed { retry += 1 }
            else if videoURL != nil { showingPlayer = true }
        } label: {
            Color.secondary.opacity(0.12)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let thumbnail {
                        Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
                    }
                }
                .overlay {
                    if failed {
                        Label("Retry video", systemImage: "arrow.clockwise")
                    } else if videoURL == nil {
                        ProgressView()
                    } else {
                        Image(systemName: "play.fill")
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                }
                .clipShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(selectBlock == nil && videoURL == nil && !failed)
        .accessibilityLabel(selectionLabel ?? (failed ? "Retry video" : title))
        .accessibilityHint(failed ? "Try downloading the video again" : "Plays the video")
        .accessibilityIdentifier("asset.preview.video")
        .task(id: [uuid, localPath, assetType, String(retry)]) {
            videoURL = nil
            thumbnail = nil
            failed = false
            do {
                let url: URL
                if let local = LocalAssetPath.resolve(localPath, title: title, assetType: assetType) {
                    url = local
                } else {
                    url = try await LGGraphAssetLoader.load(uuid: uuid, assetType: assetType)
                }
                try Task.checkCancellation()
                videoURL = url
                let frame = try? await Self.makeThumbnail(url)
                try Task.checkCancellation()
                thumbnail = frame
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .sheet(isPresented: $showingPlayer) {
            if let videoURL {
                NavigationStack {
                    NativeAppleVideo(url: videoURL, autoplay: true)
                        .accessibilityIdentifier("player.asset.video")
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showingPlayer = false }
                            }
                        }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { showingPlayer = false }
        }
    }

    static func makeThumbnail(_ url: URL) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.appliesPreferredTrackTransform = true
        return try await generator.image(at: .zero).image
    }
}
#endif
