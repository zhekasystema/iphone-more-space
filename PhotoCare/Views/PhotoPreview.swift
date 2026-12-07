import AVKit
import Photos
import SwiftUI
import UIKit

/// Полноэкранный просмотр снимков группы: листание, щипок и двойное касание для увеличения.
struct PhotoPreview: View {
    let items: [MediaItem]
    @State var selection: String
    @Environment(\.dismiss) private var dismiss

    init(items: [MediaItem], start: MediaItem) {
        self.items = items
        _selection = State(initialValue: start.id)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $selection) {
                ForEach(items) { item in
                    PreviewPage(item: item).tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .automatic : .never))
            .ignoresSafeArea()

            HStack {
                if let cur = items.first(where: { $0.id == selection }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(cur.bytes.bytesText) · \(cur.resolutionText)").font(.subheadline.bold())
                        Text(cur.asset.creationDate?.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier: "ru_RU"))) ?? "без даты")
                            .font(.caption)
                    }
                    .foregroundStyle(.white)
                }
                Spacer()
                Button("Закрыть") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(.white.opacity(0.25))
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
    }
}

private struct PreviewPage: View {
    let item: MediaItem
    @State private var image: UIImage?
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if item.isVideo {
                if let player { VideoPlayer(player: player) } else { ProgressView().tint(.white) }
            } else if let image {
                ZoomableImage(image: image)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: item.id) { await load() }
        .onDisappear { player?.pause() }
    }

    private func load() async {
        if item.isVideo {
            let opts = PHVideoRequestOptions()
            opts.deliveryMode = .highQualityFormat
            player = await withCheckedContinuation { cont in
                PHImageManager.default().requestPlayerItem(forVideo: item.asset, options: opts) { pi, _ in
                    cont.resume(returning: pi.map { AVPlayer(playerItem: $0) })
                }
            }
        } else {
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .none
            opts.isNetworkAccessAllowed = false
            // Берём крупный размер (до 3000 px по длинной стороне), чтобы увеличение было чётким.
            let side = min(CGFloat(max(item.asset.pixelWidth, item.asset.pixelHeight)), 3000)
            image = await withCheckedContinuation { cont in
                PHImageManager.default().requestImage(
                    for: item.asset, targetSize: CGSize(width: side, height: side),
                    contentMode: .aspectFit, options: opts
                ) { img, _ in cont.resume(returning: img) }
            }
        }
    }
}

/// Масштабируемое изображение на UIScrollView: щипок, перемещение, двойное касание.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never

        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.frame = scroll.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.addSubview(iv)
        context.coordinator.imageView = iv

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let scroll = g.view as? UIScrollView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let p = g.location(in: imageView)
                let z: CGFloat = 3
                let w = scroll.bounds.width / z, h = scroll.bounds.height / z
                scroll.zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
            }
        }
    }
}


/// Увеличенный снимок для «подержать» (контекстное меню): не на весь экран, как в «Фото».
struct PeekPreview: View {
    let item: MediaItem
    @State private var image: UIImage?

    private var aspect: CGFloat {
        let w = CGFloat(max(item.asset.pixelWidth, 1)), h = CGFloat(max(item.asset.pixelHeight, 1))
        return w / h
    }

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(width: 320, height: 320 / aspect)
        .task(id: item.id) {
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.isNetworkAccessAllowed = false
            image = await withCheckedContinuation { cont in
                PHImageManager.default().requestImage(
                    for: item.asset, targetSize: CGSize(width: 1200, height: 1200),
                    contentMode: .aspectFit, options: opts
                ) { img, _ in cont.resume(returning: img) }
            }
        }
    }
}
