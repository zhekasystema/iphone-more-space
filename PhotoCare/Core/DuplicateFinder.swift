import CryptoKit
import Foundation
import Photos
import UIKit
import CoreML
import Vision

struct SimilarityData: @unchecked Sendable {
    let print: VNFeaturePrintObservation
    let hash: UInt64
}

/// dHash: картинка 9×8 в градациях серого, бит = «левый пиксель ярче правого».
func dHash(_ image: CGImage) -> UInt64? {
    let w = 9, h = 8
    var pixels = [UInt8](repeating: 0, count: w * h)
    let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
        guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    guard ok else { return nil }
    var hash: UInt64 = 0
    for y in 0..<h {
        for x in 0..<(w - 1) {
            hash <<= 1
            if pixels[y * w + x] > pixels[y * w + x + 1] { hash |= 1 }
        }
    }
    return hash
}

enum DuplicateKind {
    case exact, similar
}

struct DuplicateGroup: Identifiable {
    let id = UUID()
    let kind: DuplicateKind
    let items: [MediaItem]   // items[0] — рекомендуемый «лучший» экземпляр
    var best: MediaItem { items[0] }
    var removableBytes: Int64 { items.dropFirst().reduce(0) { $0 + $1.bytes } }
}

enum SimilarityLevel: String, CaseIterable, Identifiable {
    case strict, normal, loose
    var id: String { rawValue }
    var title: String {
        switch self {
        case .strict: "Строго"
        case .normal: "Похожие"
        case .loose: "Свободно"
        }
    }
    var threshold: Float {
        switch self {
        case .strict: 0.25
        case .normal: 0.45
        case .loose: 0.70
        }
    }
    /// Допустимое расстояние Хэмминга между 64-битными хэшами яркости (dHash).
    /// Второй, независимый от Vision критерий: защищает от ложных групп из разных снимков.
    var hashDistance: Int {
        switch self {
        case .strict: 6
        case .normal: 10
        case .loose: 16
        }
    }
}

/// Снимки, которые владелец пометил «это не дубликаты» (нравятся разные ракурсы).
/// Они исключаются из всех следующих поисков; вернуть можно кнопкой «Вернуть все».
enum NotDuplicateStore {
    private static let key = "photocare.notduplicate.ids.v1"

    static func load() -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    static func add(_ ids: [String]) {
        UserDefaults.standard.set(Array(load().union(ids)), forKey: key)
    }

    static func reset() { UserDefaults.standard.removeObject(forKey: key) }
}

@MainActor @Observable
final class DuplicateScan {
    enum Phase: Equatable { case idle, scanning(String), done }

    var phase: Phase = .idle
    var progress: Double = 0
    var groups: [DuplicateGroup] = []
    var scanned = false

    private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    func start(items: [MediaItem], includeSimilar: Bool, level: SimilarityLevel) {
        task?.cancel()
        groups = []
        progress = 0
        phase = .scanning("Подготовка")
        task = Task { [weak self] in
            guard let self else { return }
            let exact = await findExact(items: items)
            if Task.isCancelled { return }
            var result = exact
            if includeSimilar {
                let used = Set(exact.flatMap { $0.items.map(\.id) })
                let rest = items.filter { !$0.isVideo && !used.contains($0.id) }
                let similar = await findSimilar(items: rest, level: level)
                if Task.isCancelled { return }
                result += similar
            }
            // Убираем снимки, помеченные «не дубликат»; группы, где осталось меньше двух, пропадают.
            let ignored = NotDuplicateStore.load()
            if !ignored.isEmpty {
                result = result.compactMap { g in
                    let rest = g.items.filter { !ignored.contains($0.id) }
                    return rest.count > 1 ? DuplicateGroup(kind: g.kind, items: rest) : nil
                }
            }
            groups = result.sorted { $0.removableBytes > $1.removableBytes }
            scanned = true
            phase = .done
            progress = 1
        }
    }

    // MARK: Точные копии

    /// Сначала отбираем кандидатов по дешёвым признакам (тип, размер файла, разрешение, длительность),
    /// и только у них считаем SHA-256. Так не приходится читать всю медиатеку целиком.
    private func findExact(items: [MediaItem]) async -> [DuplicateGroup] {
        var buckets: [String: [MediaItem]] = [:]
        for it in items where it.bytes > 0 {
            let a = it.asset
            let key = "\(a.mediaType.rawValue)|\(it.bytes)|\(a.pixelWidth)x\(a.pixelHeight)|\(Int(a.duration.rounded()))"
            buckets[key, default: []].append(it)
        }
        let candidates = buckets.values.filter { $0.count > 1 }
        let total = max(candidates.reduce(0) { $0 + $1.count }, 1)
        var done = 0
        var out: [DuplicateGroup] = []

        for bucket in candidates {
            var byHash: [String: [MediaItem]] = [:]
            for it in bucket {
                if Task.isCancelled { return [] }
                phase = .scanning("Сверяю содержимое (\(done + 1) из \(total))")
                if let hash = await Self.sha256(of: it.asset) {
                    byHash[hash, default: []].append(it)
                }
                done += 1
                progress = Double(done) / Double(total) * 0.5
            }
            for (_, same) in byHash where same.count > 1 {
                out.append(DuplicateGroup(kind: .exact, items: Self.ranked(same)))
            }
        }
        return out
    }

    private static func sha256(of asset: PHAsset) async -> String? {
        guard let res = ResourcePicker.primary(for: asset) else { return nil }
        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = false
        return await withCheckedContinuation { cont in
            var hasher = SHA256()
            PHAssetResourceManager.default().requestData(for: res, options: opts, dataReceivedHandler: { data in
                hasher.update(data: data)
            }, completionHandler: { error in
                if error != nil {
                    cont.resume(returning: nil)
                } else {
                    cont.resume(returning: hasher.finalize().map { String(format: "%02x", $0) }.joined())
                }
            })
        }
    }

    // MARK: Похожие фото

    private func findSimilar(items: [MediaItem], level: SimilarityLevel) async -> [DuplicateGroup] {
        let threshold = level.threshold
        // Порядок по дате: сравниваем каждый снимок с ближайшими по времени (серии, повторы).
        let sorted = items.sorted { ($0.asset.creationDate ?? .distantPast) < ($1.asset.creationDate ?? .distantPast) }
        var prints: [SimilarityData?] = []
        prints.reserveCapacity(sorted.count)

        for (i, it) in sorted.enumerated() {
            if Task.isCancelled { return [] }
            if i % 20 == 0 {
                phase = .scanning("Анализирую снимки (\(i + 1) из \(sorted.count))")
                progress = 0.5 + Double(i) / Double(max(sorted.count, 1)) * 0.45
            }
            prints.append(await Self.featurePrint(for: it.asset))
        }

        phase = .scanning("Группирую похожие")
        let window = 60
        var assigned = Set<Int>()
        var groups: [DuplicateGroup] = []

        for i in sorted.indices {
            if Task.isCancelled { return [] }
            guard !assigned.contains(i), let anchor = prints[i] else { continue }
            let anchorAspect = Self.aspect(sorted[i])
            var cluster = [i]
            let upper = min(i + window, sorted.count - 1)
            if i < upper {
                for j in (i + 1)...upper where !assigned.contains(j) {
                    guard let other = prints[j] else { continue }
                    // 1) такой же формат кадра, 2) близкий хэш яркости, 3) близкий отпечаток Vision
                    guard abs(Self.aspect(sorted[j]) - anchorAspect) < 0.03 else { continue }
                    guard (anchor.hash ^ other.hash).nonzeroBitCount <= level.hashDistance else { continue }
                    var distance: Float = 0
                    if (try? anchor.print.computeDistance(&distance, to: other.print)) != nil, distance < threshold {
                        cluster.append(j)
                    }
                }
            }
            if cluster.count > 1 {
                cluster.forEach { assigned.insert($0) }
                groups.append(DuplicateGroup(kind: .similar, items: Self.ranked(cluster.map { sorted[$0] })))
            }
        }
        return groups
    }

    private static func aspect(_ item: MediaItem) -> Double {
        let a = Double(min(item.asset.pixelWidth, item.asset.pixelHeight))
        let b = Double(max(item.asset.pixelWidth, item.asset.pixelHeight))
        return b > 0 ? a / b : 0
    }

    private static func featurePrint(for asset: PHAsset) async -> SimilarityData? {
        let image: CGImage? = await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = false
            opts.isSynchronous = false
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 299, height: 299), contentMode: .aspectFill, options: opts) { img, _ in
                cont.resume(returning: img?.cgImage)
            }
        }
        guard let image else { return nil }
        return await Task.detached(priority: .utility) { () -> SimilarityData? in
            let request = VNGenerateImageFeaturePrintRequest()
            #if targetEnvironment(simulator)
            // В симуляторе нет нейродвижка — считаем на процессоре.
            if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                request.setComputeDevice(cpu, for: .main)
            }
            #endif
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
                guard let obs = request.results?.first, let hash = dHash(image) else { return nil }
                return SimilarityData(print: obs, hash: hash)
            } catch {
                return nil
            }
        }.value
    }

    /// «Лучший» экземпляр — первый: больше пикселей → больше файл → избранное → раньше снят.
    static func ranked(_ items: [MediaItem]) -> [MediaItem] {
        items.sorted { a, b in
            if a.pixelCount != b.pixelCount { return a.pixelCount > b.pixelCount }
            if a.bytes != b.bytes { return a.bytes > b.bytes }
            if a.asset.isFavorite != b.asset.isFavorite { return a.asset.isFavorite }
            return (a.asset.creationDate ?? .distantFuture) < (b.asset.creationDate ?? .distantFuture)
        }
    }
}
