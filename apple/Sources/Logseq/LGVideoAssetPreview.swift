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
    @State private var isPlayable = true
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
                let preview = try await Self.inspect(url)
                try Task.checkCancellation()
                isPlayable = preview.isPlayable
                videoURL = url
                thumbnail = preview.thumbnail
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .sheet(isPresented: $showingPlayer) {
            if let videoURL {
                NavigationStack {
                    NativeAppleVideo(url: videoURL, autoplay: true, isPlayable: isPlayable)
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

    private nonisolated static let unplayableThumbnailErrors: Set<AVError.Code> = [
        .decoderNotFound, .fileFormatNotRecognized, .fileFailedToParse, .noSourceTrack,
    ]

    @concurrent private static func inspect(_ url: URL) async throws -> (isPlayable: Bool, thumbnail: CGImage?) {
        let asset = AVURLAsset(url: url)
        if (try? await asset.load(.isPlayable)) == false { return (false, nil) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.appliesPreferredTrackTransform = true
        do {
            return (true, try await generator.image(at: .zero).image)
        } catch let error as AVError {
            return (!unplayableThumbnailErrors.contains(error.code), nil)
        } catch {
            try Task.checkCancellation()
            return (true, nil)
        }
    }
}
#endif
