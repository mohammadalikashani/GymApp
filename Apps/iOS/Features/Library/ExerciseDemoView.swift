import SwiftUI
import AVKit
import GymDomain
import GymPersistence

/// Plays an exercise demo from local files only: a looping video, or still frames cycled like a GIF.
struct ExerciseDemoView: View {
    let asset: MediaAsset?
    let locator: MediaLocator
    var frameInterval: Double = 0.9
    var contentMode: ContentMode = .fit

    var body: some View {
        ZStack {
            Theme.surfaceRaised
            if let asset {
                switch asset.kind {
                case .video:
                    if let url = locator.urls(for: asset).first { LoopingVideoView(url: url) }
                case .imageSequence, .image:
                    FrameSequenceView(urls: locator.urls(for: asset), interval: frameInterval, contentMode: contentMode)
                }
            } else {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 44))
                    .foregroundStyle(.tertiary)
            }
        }
        .clipped()
    }
}

struct FrameSequenceView: View {
    let urls: [URL]
    let interval: Double
    var contentMode: ContentMode = .fit
    @State private var images: [UIImage] = []

    var body: some View {
        TimelineView(.periodic(from: .now, by: interval)) { context in
            if !images.isEmpty {
                let i = Int(context.date.timeIntervalSinceReferenceDate / interval) % images.count
                Image(uiImage: images[i])
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            }
        }
        .task(id: urls) {
            images = urls.compactMap { UIImage(contentsOfFile: $0.path) }
        }
    }
}

struct LoopingVideoView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        player.isMuted = true
        context.coordinator.looper = AVPlayerLooper(player: player, templateItem: item)
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        player.play()
        return view
    }

    func updateUIView(_ uiView: PlayerView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator { var looper: AVPlayerLooper? }

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// Small static thumbnail (first frame) for lists.
struct ExerciseThumbnail: View {
    let asset: MediaAsset?
    let locator: MediaLocator
    var size: CGFloat = 52

    var body: some View {
        Group {
            if let asset, let url = locator.thumbnailURL(for: asset), let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .background(Theme.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
