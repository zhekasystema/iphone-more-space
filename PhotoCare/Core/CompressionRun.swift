import AVFoundation
import Foundation
import Photos
import UIKit
import UserNotifications

/// Ящик для значения, которое записывается внутри performChanges.
private final class Box<T>: @unchecked Sendable {
    var value: T?
}

enum LibraryWriter {
    /// Сохраняет сжатый файл в медиатеку как новый объект с датой, местом, избранным и альбомами оригинала.
    /// Оригинал не затрагивается.
    static func addCopy(of original: MediaItem, stagedURL: URL) async throws -> String {
        let box = Box<String>()
        let asset = original.asset
        let isVideo = original.isVideo
        let name = (original.filename as NSString).deletingPathExtension + "." + (isVideo ? "MOV" : "HEIC")

        let albums = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        var userAlbums: [PHAssetCollection] = []
        albums.enumerateObjects { c, _, _ in
            if c.assetCollectionType == .album, c.canPerform(.addContent) { userAlbums.append(c) }
        }

        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let ro = PHAssetResourceCreationOptions()
            ro.originalFilename = name
            ro.shouldMoveFile = false
            req.addResource(with: isVideo ? .video : .photo, fileURL: stagedURL, options: ro)
            req.creationDate = asset.creationDate
            req.location = asset.location
            req.isFavorite = asset.isFavorite
            req.isHidden = asset.isHidden
            if let placeholder = req.placeholderForCreatedAsset {
                box.value = placeholder.localIdentifier
                for album in userAlbums {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                }
            }
        }
        guard let id = box.value else { throw CompressionError(message: "Фото не сохранилось в медиатеку") }
        return id
    }

    /// Перечитывает созданный объект из медиатеки и сверяет его с оригиналом.
    static func verifyCreated(id: String, original: MediaItem, expectedBytes: Int64) -> [String] {
        guard let created = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            return ["копия не найдена в медиатеке"]
        }
        var problems: [String] = []
        let o = original.asset
        if let a = o.creationDate, let b = created.creationDate, abs(a.timeIntervalSince(b)) > 1 {
            problems.append("дата отличается")
        }
        if o.location != nil, created.location == nil { problems.append("пропало место съёмки") }
        if original.isVideo && abs(o.duration - created.duration) > 0.6 { problems.append("длительность отличается") }
        if !original.isVideo {
            let resized = created.pixelWidth != o.pixelWidth || created.pixelHeight != o.pixelHeight
            _ = resized // изменение размера — осознанный выбор пользователя, не ошибка
            if created.pixelWidth == 0 { problems.append("нулевой размер изображения") }
        }
        if let res = ResourcePicker.primary(for: created) {
            let size = ResourcePicker.fileSize(res)
            if size > 0, expectedBytes > 0, abs(Double(size) - Double(expectedBytes)) / Double(expectedBytes) > 0.25 {
                problems.append("размер копии неожиданно отличается")
            }
        } else {
            problems.append("у копии нет файла")
        }
        return problems
    }

    /// Показывает системное подтверждение iOS; удалённое попадает в «Недавно удалённые».
    static func delete(assets: [PHAsset]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }
    }
}

@MainActor @Observable
final class CompressionRun {
    enum RowState: Equatable {
        case waiting
        case working
        case ready
        case skipped(String)
        case failed(String)
        case kept       // копия сохранена, оригинал оставлен
        case replaced   // копия сохранена, оригинал удалён (в «Недавно удалённых»)
    }

    struct Row: Identifiable {
        let item: MediaItem
        var state: RowState = .waiting
        var stagedURL: URL?
        var newBytes: Int64 = 0
        var include = true
        var id: String { item.id }
        var saved: Int64 { max(item.bytes - newBytes, 0) }
    }

    enum Phase { case running, review, applying, finished }

    var rows: [Row]
    var phase: Phase = .running
    var processed = 0
    var currentName = ""
    var itemProgress: Double = 0
    var currentIsVideo = false
    var message: String?
    var freeBefore: Int64 = StorageInfo.freeBytes()
    var freeAfter: Int64 = 0
    var applyProgress = 0
    var applyTotal = 0

    let settings: CompressionSettings
    private let stagingDir: URL
    private var task: Task<Void, Never>?

    init(items: [MediaItem], settings: CompressionSettings) {
        self.rows = items.map { Row(item: $0) }
        self.settings = settings
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoCareStaging", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.stagingDir = dir
    }

    // MARK: Итоги

    var readyRows: [Row] { rows.filter { $0.state == .ready } }
    var selectedReady: [Row] { rows.filter { $0.state == .ready && $0.include } }
    var skippedCount: Int { rows.filter { if case .skipped = $0.state { return true } else { return false } }.count }
    var failedCount: Int { rows.filter { if case .failed = $0.state { return true } else { return false } }.count }

    var selectedOriginalBytes: Int64 { selectedReady.reduce(0) { $0 + $1.item.bytes } }
    var selectedNewBytes: Int64 { selectedReady.reduce(0) { $0 + $1.newBytes } }
    var selectedSaved: Int64 { max(selectedOriginalBytes - selectedNewBytes, 0) }

    var replacedRows: [Row] { rows.filter { $0.state == .replaced } }
    var replacedSaved: Int64 { replacedRows.reduce(0) { $0 + $1.saved } }
    var keptRows: [Row] { rows.filter { $0.state == .kept } }

    // MARK: Обработка

    func start() {
        guard task == nil else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        var bgID = UIBackgroundTaskIdentifier.invalid
        bgID = UIApplication.shared.beginBackgroundTask(withName: "photocare.compress") {
            UIApplication.shared.endBackgroundTask(bgID)
            bgID = .invalid
        }
        task = Task { [weak self] in
            guard let self else { return }
            defer { if bgID != .invalid { UIApplication.shared.endBackgroundTask(bgID) } }
            for i in rows.indices {
                if Task.isCancelled { break }
                rows[i].state = .working
                currentName = rows[i].item.filename
                currentIsVideo = rows[i].item.isVideo
                itemProgress = 0
                let outcome = await Pipeline.process(item: rows[i].item, settings: settings, stagingDir: stagingDir) { [weak self] p in
                    Task { @MainActor in self?.itemProgress = p }
                }
                switch outcome {
                case .staged(let url, let bytes):
                    rows[i].state = .ready
                    rows[i].stagedURL = url
                    rows[i].newBytes = bytes
                case .skipped(let why): rows[i].state = .skipped(why)
                case .failed(let why): rows[i].state = .failed(why)
                }
                processed += 1
            }
            for i in rows.indices where rows[i].state == .waiting || rows[i].state == .working {
                rows[i].state = .skipped("Не обработано (остановлено)")
            }
            // Уже хорошо сжатые (другой программой) прячем из списка, чтобы не мозолили глаза.
            // Вернуть их можно переключателем «Показывать уже сжатые».
            ProcessedStore.add(rows.compactMap {
                if case .skipped(let why) = $0.state, why == Pipeline.alreadySmallReason { return $0.item.id }
                return nil
            })
            UIApplication.shared.isIdleTimerDisabled = false
            phase = .review
            notifyFinished()
        }
    }

    /// Локальное уведомление (без сети), только если приложение не на экране.
    private func notifyFinished() {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = "Сжатие завершено"
        c.body = readyRows.isEmpty
            ? "Подходящих для замены файлов не нашлось."
            : "Готово к проверке: \(readyRows.count). Откройте приложение, чтобы подтвердить замену."
        c.sound = .default
        let r = UNNotificationRequest(identifier: "photocare.done", content: c, trigger: nil)
        UNUserNotificationCenter.current().add(r)
    }

    /// Остановить после текущего файла; уже готовые результаты остаются на проверку.
    func stop() {
        task?.cancel()
    }

    // MARK: Применение

    /// 1) сохраняет копии, 2) проверяет их, 3) только потом, если выбрано, просит iOS удалить оригиналы.
    func apply(deleteOriginals: Bool) async {
        phase = .applying
        UIApplication.shared.isIdleTimerDisabled = true
        let indices = rows.indices.filter { rows[$0].state == .ready && rows[$0].include }
        applyTotal = indices.count
        applyProgress = 0
        var verified: [(index: Int, assetID: String)] = []

        for i in indices {
            let row = rows[i]
            do {
                guard let url = row.stagedURL else { throw CompressionError(message: "нет файла") }
                let id = try await LibraryWriter.addCopy(of: row.item, stagedURL: url)
                // Сразу помечаем и копию, и оригинал: если приложение свернут или закроют посреди пачки,
                // файл не повиснет в ленте и не будет сжат повторно (копии плодились).
                ProcessedStore.add([id, row.item.id])
                let problems = LibraryWriter.verifyCreated(id: id, original: row.item, expectedBytes: row.newBytes)
                if problems.isEmpty {
                    verified.append((i, id))
                } else {
                    // Оригинал не трогаем. Сомнительную копию автоматически не удаляем
                    // (iOS спросил бы подтверждение посреди пакета) — просим убрать вручную.
                    rows[i].state = .failed("Копия не прошла проверку (\(problems.joined(separator: ", "))). Оригинал на месте; лишнюю копию удалите вручную.")
                }
            } catch {
                rows[i].state = .failed("Не удалось сохранить копию: \(error.localizedDescription)")
            }
            applyProgress += 1
        }

        // Копия и её оригинал считаются обработанными: в списке «Сжатие» их по умолчанию не показываем.
        ProcessedStore.add(verified.flatMap { [$0.assetID, rows[$0.index].item.id] })

        if deleteOriginals, !verified.isEmpty {
            do {
                try await LibraryWriter.delete(assets: verified.map { rows[$0.index].item.asset })
                for v in verified { rows[v.index].state = .replaced }
                StatsStore.add(.compression, bytes: verified.reduce(Int64(0)) { $0 + rows[$1.index].saved }, files: verified.count)
                message = "Оригиналы перемещены в «Недавно удалённые». Место освободится, когда вы очистите этот альбом в приложении «Фото» (или через 30 дней)."
            } catch {
                for v in verified { rows[v.index].state = .kept }
                message = "Удаление оригиналов отменено. Сжатые копии сохранены, оригиналы остались на месте."
            }
        } else {
            for v in verified { rows[v.index].state = .kept }
            if !verified.isEmpty {
                message = "Сжатые копии сохранены, оригиналы оставлены. Удалить их можно позже вручную."
            }
        }

        cleanup()
        freeAfter = StorageInfo.freeBytes()
        UIApplication.shared.isIdleTimerDisabled = false
        phase = .finished
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: stagingDir)
    }

    static func cleanOldStaging() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoCareStaging", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }
}
