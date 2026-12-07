import Foundation
import Photos
import SwiftUI

// MARK: - Форматирование

extension Int64 {
    /// «12,4 МБ»
    var bytesText: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

func ruPlural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    let m100 = n % 100
    let m10 = n % 10
    if m100 >= 11 && m100 <= 14 { return many }
    switch m10 {
    case 1: return one
    case 2, 3, 4: return few
    default: return many
    }
}

func filesText(_ n: Int) -> String {
    "\(n) \(ruPlural(n, "файл", "файла", "файлов"))"
}

func percentText(saved: Int64, of total: Int64) -> String {
    guard total > 0 else { return "0 %" }
    let p = Double(saved) / Double(total) * 100
    return String(format: "%.0f %%", p)
}

func durationText(_ seconds: TimeInterval) -> String {
    let s = Int(seconds.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: - Место на устройстве

enum StorageInfo {
    static func freeBytes() -> Int64 {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static func totalBytes() -> Int64 {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey])
        return Int64(values?.volumeTotalCapacity ?? 0)
    }
}

// MARK: - Элемент медиатеки

struct MediaItem: Identifiable, Hashable {
    let asset: PHAsset
    let bytes: Int64
    let filename: String

    var id: String { asset.localIdentifier }
    var isVideo: Bool { asset.mediaType == .video }
    var isLivePhoto: Bool { asset.mediaSubtypes.contains(.photoLive) }
    var pixelCount: Int { asset.pixelWidth * asset.pixelHeight }
    var resolutionText: String { "\(asset.pixelWidth)×\(asset.pixelHeight)" }

    static func == (l: MediaItem, r: MediaItem) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum ResourcePicker {
    /// Текущая версия файла (с правками, если они есть).
    static func primary(for asset: PHAsset) -> PHAssetResource? {
        let res = PHAssetResource.assetResources(for: asset)
        if asset.mediaType == .video {
            return res.first { $0.type == .fullSizeVideo } ?? res.first { $0.type == .video }
        }
        return res.first { $0.type == .fullSizePhoto } ?? res.first { $0.type == .photo }
    }

    /// Размер файла без чтения данных. Ключ fileSize не документирован, но давно стабилен;
    /// при неудаче возвращаем 0, и интерфейс показывает «размер неизвестен».
    static func fileSize(_ r: PHAssetResource) -> Int64 {
        (r.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
    }
}

// MARK: - Хранилище списка медиатеки

@MainActor @Observable
final class LibraryStore {
    var authStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    var items: [MediaItem] = []
    var isLoading = false

    var hasAccess: Bool { authStatus == .authorized || authStatus == .limited }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authStatus = status
        if hasAccess { await reload() }
    }

    func refreshStatus() {
        authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func reload() async {
        guard hasAccess, !isLoading else { return }
        isLoading = true
        let loaded = await Task.detached(priority: .userInitiated) { () -> [MediaItem] in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(
                format: "mediaType == %d OR mediaType == %d",
                PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
            )
            let fetch = PHAsset.fetchAssets(with: options)
            var out: [MediaItem] = []
            out.reserveCapacity(fetch.count)
            fetch.enumerateObjects { asset, _, _ in
                let res = ResourcePicker.primary(for: asset)
                let size = res.map(ResourcePicker.fileSize) ?? 0
                out.append(MediaItem(asset: asset, bytes: size, filename: res?.originalFilename ?? "—"))
            }
            return out
        }.value
        items = loaded
        isLoading = false
    }
}

// MARK: - Миниатюра

struct AssetThumbnail: View {
    let asset: PHAsset
    var side: CGFloat = 56
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemFill)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: asset.mediaType == .video ? "video" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if asset.mediaType == .video {
                Image(systemName: "play.fill")
                    .font(.system(size: 9))
                    .padding(3)
                    .background(.black.opacity(0.55), in: Circle())
                    .foregroundStyle(.white)
                    .padding(3)
            }
        }
        .task(id: asset.localIdentifier) {
            image = await ThumbnailLoader.load(asset, side: side)
        }
    }
}

enum ThumbnailLoader {
    static func load(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        let scale: CGFloat = 3
        let size = CGSize(width: side * scale, height: side * scale)
        return await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = false
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: opts) { img, _ in
                cont.resume(returning: img)
            }
        }
    }
}


/// Идентификаторы файлов, которые приложение уже сжимало: созданные копии и их оригиналы.
/// Хранится на устройстве (UserDefaults); по умолчанию такие файлы в списке скрыты.
enum ProcessedStore {
    private static let key = "photocare.processed.ids.v1"

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func add(_ ids: [String]) {
        var all = load()
        all.formUnion(ids)
        UserDefaults.standard.set(Array(all), forKey: key)
    }
}


/// Накопительная статистика: сколько места освобождено за всё время.
/// Считаются только файлы, оригиналы которых реально отправлены в «Недавно удалённые».
enum StatsStore {
    enum Kind: String { case compression, duplicates }

    struct Entry { var bytes: Int64; var files: Int }

    static func key(_ k: Kind, _ f: String) -> String { "photocare.stats.\(k.rawValue).\(f)" }

    static func entry(_ k: Kind) -> Entry {
        let d = UserDefaults.standard
        return Entry(bytes: Int64(d.integer(forKey: key(k, "bytes"))), files: d.integer(forKey: key(k, "files")))
    }

    static func add(_ k: Kind, bytes: Int64, files: Int) {
        guard files > 0 else { return }
        let e = entry(k)
        let d = UserDefaults.standard
        d.set(Int(e.bytes + bytes), forKey: key(k, "bytes"))
        d.set(e.files + files, forKey: key(k, "files"))
    }

    static func reset() {
        let d = UserDefaults.standard
        for k in [Kind.compression, .duplicates] {
            d.removeObject(forKey: key(k, "bytes"))
            d.removeObject(forKey: key(k, "files"))
        }
    }
}

/// Строка «Освобождено» для экранов. Читает счётчик через @AppStorage, поэтому обновляется сразу.
struct SavingsRow: View {
    let title: String
    let unit: (Int) -> String
    @AppStorage private var bytes: Int
    @AppStorage private var files: Int

    init(kind: StatsStore.Kind, title: String, unit: @escaping (Int) -> String) {
        self.title = title
        self.unit = unit
        _bytes = AppStorage(wrappedValue: 0, StatsStore.key(kind, "bytes"))
        _files = AppStorage(wrappedValue: 0, StatsStore.key(kind, "files"))
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(files == 0 ? "пока ничего" : unit(files))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Int64(bytes).bytesText).bold()
        }
    }
}
