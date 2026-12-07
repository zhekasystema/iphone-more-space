import AVFoundation
import CoreLocation
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

struct CompressionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Фото

enum ImageCompressor {
    /// Вспомогательные данные, которые стоит перенести: HDR-карта усиления, глубина портрета и т. п.
    private static var auxiliaryTypes: [CFString] {
        var list: [CFString] = [
            kCGImageAuxiliaryDataTypeDepth,
            kCGImageAuxiliaryDataTypeDisparity,
            kCGImageAuxiliaryDataTypePortraitEffectsMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte,
        ]
        list.append(kCGImageAuxiliaryDataTypeHDRGainMap)
        return list
    }

    /// Перекодирует файл в HEIC. Метаданные (EXIF, GPS, TIFF, MakerNote, ориентация, цветовой профиль)
    /// переносятся. Возвращает размеры результата в пикселях.
    static func compress(source: URL, destination: URL, quality: Double, maxSide: Int) throws -> (width: Int, height: Int) {
        do {
            return try encode(source: source, destination: destination, quality: quality, maxSide: maxSide, withAuxiliary: true)
        } catch {
            // Некоторые снимки не принимают перенос вспомогательных данных (карта глубины и т. п.).
            // Пробуем без них: лучше сжатый снимок без дополнительной карты, чем отказ.
            try? FileManager.default.removeItem(at: destination)
            return try encode(source: source, destination: destination, quality: quality, maxSide: maxSide, withAuxiliary: false)
        }
    }

    private static func encode(source: URL, destination: URL, quality: Double, maxSide: Int, withAuxiliary: Bool) throws -> (width: Int, height: Int) {
        let srcOpts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(source as CFURL, srcOpts), CGImageSourceGetCount(src) >= 1 else {
            throw CompressionError(message: "Не удалось открыть изображение")
        }
        guard let dst = CGImageDestinationCreateWithURL(destination as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            throw CompressionError(message: "Эта версия iOS не умеет сохранять HEIC")
        }

        var props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
        let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        props[kCGImageDestinationLossyCompressionQuality] = quality

        var outW = w, outH = h

        if maxSide > 0, max(w, h) > maxSide {
            // Уменьшение: поворот применяем к пикселям, поэтому ориентацию сбрасываем.
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSide,
            ]
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
                throw CompressionError(message: "Не удалось уменьшить изображение")
            }
            props[kCGImagePropertyOrientation] = 1
            if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                props[kCGImagePropertyTIFFDictionary] = tiff
            }
            props.removeValue(forKey: kCGImagePropertyPixelWidth)
            props.removeValue(forKey: kCGImagePropertyPixelHeight)
            if var exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                exif[kCGImagePropertyExifPixelXDimension] = thumb.width
                exif[kCGImagePropertyExifPixelYDimension] = thumb.height
                props[kCGImagePropertyExifDictionary] = exif
            }
            CGImageDestinationAddImage(dst, thumb, props as CFDictionary)
            outW = thumb.width
            outH = thumb.height
        } else {
            CGImageDestinationAddImageFromSource(dst, src, 0, props as CFDictionary)
            for type in auxiliaryTypes where withAuxiliary {
                if let info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, type) {
                    CGImageDestinationAddAuxiliaryDataInfo(dst, type, info)
                }
            }
        }

        guard CGImageDestinationFinalize(dst) else {
            throw CompressionError(message: "Не удалось записать HEIC")
        }
        return (outW, outH)
    }
}

// MARK: - Видео

enum VideoCompressor {
    static func compress(asset: AVAsset, destination: URL, preset: String, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: destination)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw CompressionError(message: "Видео не поддерживается выбранным режимом")
        }
        // Переносим метаданные (дата, место съёмки и т. п.).
        if let meta = try? await asset.load(.metadata) {
            session.metadata = meta
        }
        if #available(iOS 18.0, *) {
            final class SessionBox: @unchecked Sendable { let value: AVAssetExportSession; init(_ v: AVAssetExportSession) { value = v } }
            let box = SessionBox(session)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await box.value.export(to: destination, as: .mov) }
                group.addTask {
                    for await state in box.value.states(updateInterval: 0.3) {
                        if case .exporting(let progress) = state { onProgress(progress.fractionCompleted) }
                    }
                }
                for try await _ in group {}
            }
        } else {
            session.outputURL = destination
            session.outputFileType = .mov
            final class OldBox: @unchecked Sendable { let value: AVAssetExportSession; init(_ v: AVAssetExportSession) { value = v } }
            let oldBox = OldBox(session)
            let poller = Task {
                while !Task.isCancelled {
                    onProgress(Double(oldBox.value.progress))
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            await session.export()
            poller.cancel()
            guard session.status == .completed else {
                throw session.error ?? CompressionError(message: "Не удалось сжать видео")
            }
        }
    }
}

// MARK: - Проверка результата

enum Verifier {
    /// Возвращает список проблем; пустой список = результат годен.
    static func verifyImage(source: URL, result: URL, expectResize: Bool, expectedSize: (Int, Int)) -> [String] {
        var problems: [String] = []
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let rs = CGImageSourceCreateWithURL(result as CFURL, opts), CGImageSourceGetCount(rs) == 1,
              let rp = CGImageSourceCopyPropertiesAtIndex(rs, 0, nil) as? [CFString: Any] else {
            return ["результат не открывается"]
        }
        // Реально декодируем пиксели, а не только читаем заголовок.
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if CGImageSourceCreateThumbnailAtIndex(rs, 0, thumbOpts as CFDictionary) == nil {
            problems.append("изображение не декодируется")
        }
        let rw = (rp[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let rh = (rp[kCGImagePropertyPixelHeight] as? Int) ?? 0
        if rw != expectedSize.0 || rh != expectedSize.1 {
            problems.append("размер в пикселях не совпал")
        }

        guard let ss = CGImageSourceCreateWithURL(source as CFURL, opts),
              let sp = CGImageSourceCopyPropertiesAtIndex(ss, 0, nil) as? [CFString: Any] else {
            return problems
        }
        let sExif = sp[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let rExif = rp[kCGImagePropertyExifDictionary] as? [CFString: Any]
        if let d = sExif?[kCGImagePropertyExifDateTimeOriginal] as? String,
           (rExif?[kCGImagePropertyExifDateTimeOriginal] as? String) != d {
            problems.append("потеряна дата съёмки в EXIF")
        }
        let sGPS = sp[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        let rGPS = rp[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        if sGPS?[kCGImagePropertyGPSLatitude] != nil, rGPS?[kCGImagePropertyGPSLatitude] == nil {
            problems.append("потеряны координаты GPS")
        }
        if !expectResize {
            let so = sp[kCGImagePropertyOrientation] as? Int
            let ro = rp[kCGImagePropertyOrientation] as? Int
            if so != nil, so != ro { problems.append("изменилась ориентация") }
        }
        return problems
    }

    static func verifyVideo(source: AVAsset, result: URL) async -> [String] {
        var problems: [String] = []
        let out = AVURLAsset(url: result)
        do {
            let playable = try await out.load(.isPlayable)
            if !playable { problems.append("видео не воспроизводится") }
            let outDur = try await out.load(.duration).seconds
            let srcDur = try await source.load(.duration).seconds
            if abs(outDur - srcDur) > 0.6 { problems.append("длительность изменилась") }
            let vTracks = try await out.loadTracks(withMediaType: .video)
            if vTracks.isEmpty { problems.append("нет видеодорожки") }
            let srcAudio = try await source.loadTracks(withMediaType: .audio)
            let outAudio = try await out.loadTracks(withMediaType: .audio)
            if !srcAudio.isEmpty && outAudio.isEmpty { problems.append("пропал звук") }

            let gen = AVAssetImageGenerator(asset: out)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 256, height: 256)
            let mid = CMTime(seconds: max(outDur / 2, 0), preferredTimescale: 600)
            _ = try await gen.image(at: mid).image
        } catch {
            problems.append("проверка не пройдена: \(error.localizedDescription)")
        }
        return problems
    }
}

// MARK: - Конвейер обработки одного элемента

enum Outcome {
    case staged(url: URL, newBytes: Int64)
    case skipped(String)
    case failed(String)
}

enum Pipeline {
    /// Причина пропуска «уже сжато»; по ней такие файлы прячутся из списка.
    static let alreadySmallReason = "Уже хорошо сжато: выигрыш меньше 10 %"

    /// Минимальный выигрыш, при котором результат вообще предлагается пользователю.
    static let minimumGain = 0.10

    static func process(item: MediaItem, settings: CompressionSettings, stagingDir: URL, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Outcome {
        if item.isVideo {
            return await processVideo(item: item, settings: settings, stagingDir: stagingDir, onProgress: onProgress)
        }
        return await processPhoto(item: item, settings: settings, stagingDir: stagingDir)
    }

    // MARK: Фото

    private static func processPhoto(item: MediaItem, settings: CompressionSettings, stagingDir: URL) async -> Outcome {
        if item.isLivePhoto {
            return .skipped("Live Photo пропущено: при пересохранении исчезло бы движение")
        }
        guard let resource = ResourcePicker.primary(for: item.asset) else {
            return .skipped("Не найден файл оригинала")
        }
        let uti = resource.uniformTypeIdentifier
        let allowed = [UTType.jpeg.identifier, UTType.heic.identifier, UTType.heif.identifier]
            + (settings.includePNG ? [UTType.png.identifier] : [])
        guard allowed.contains(uti) else {
            return .skipped("Формат пропущен (\(UTType(uti)?.preferredFilenameExtension?.uppercased() ?? "другой"))")
        }
        let origBytes = item.bytes > 0 ? item.bytes : ResourcePicker.fileSize(resource)

        let ext = UTType(uti)?.preferredFilenameExtension ?? "img"
        let srcURL = stagingDir.appendingPathComponent("src-\(UUID().uuidString).\(ext)")
        let outURL = stagingDir.appendingPathComponent("\(UUID().uuidString).heic")
        defer { try? FileManager.default.removeItem(at: srcURL) }

        do {
            try await writeResource(resource, to: srcURL, allowNetwork: settings.allowNetwork)
        } catch {
            return .skipped(settings.allowNetwork
                ? "Не удалось получить оригинал: \(error.localizedDescription)"
                : "Оригинал в iCloud, на телефоне его нет (можно разрешить загрузку в параметрах)")
        }

        let quality = settings.photoQuality
        let maxSide = settings.photoMaxSide.rawValue
        let sourceBytes = origBytes > 0 ? origBytes : ((try? FileManager.default.attributesOfItem(atPath: srcURL.path)[.size] as? Int64) ?? 0)

        do {
            let smart = settings.level == .smart
            let size = try await Task.detached(priority: .userInitiated) { () -> (width: Int, height: Int) in
                if smart {
                    let r = try SmartPhoto.compress(source: srcURL, destination: outURL, maxSide: maxSide)
                    return (r.width, r.height)
                }
                return try ImageCompressor.compress(source: srcURL, destination: outURL, quality: quality, maxSide: maxSide)
            }.value

            let newBytes = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0
            guard newBytes > 0 else {
                try? FileManager.default.removeItem(at: outURL)
                return .failed("Пустой результат")
            }
            if Double(newBytes) > Double(sourceBytes) * (1 - minimumGain) {
                try? FileManager.default.removeItem(at: outURL)
                return .skipped(Pipeline.alreadySmallReason)
            }

            let resized = maxSide > 0 && max(item.asset.pixelWidth, item.asset.pixelHeight) > maxSide
            let problems = Verifier.verifyImage(source: srcURL, result: outURL, expectResize: resized, expectedSize: size)
            if !problems.isEmpty {
                try? FileManager.default.removeItem(at: outURL)
                return .failed("Проверка не пройдена: " + problems.joined(separator: ", "))
            }
            return .staged(url: outURL, newBytes: newBytes)
        } catch {
            try? FileManager.default.removeItem(at: outURL)
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Видео

    private static func processVideo(item: MediaItem, settings: CompressionSettings, stagingDir: URL, onProgress: @escaping @Sendable (Double) -> Void) async -> Outcome {
        let outURL = stagingDir.appendingPathComponent("\(UUID().uuidString).mov")
        let avAsset: AVAsset
        do {
            avAsset = try await requestAVAsset(item.asset, allowNetwork: settings.allowNetwork)
        } catch {
            return .skipped(settings.allowNetwork
                ? "Не удалось получить видео: \(error.localizedDescription)"
                : "Видео в iCloud, на телефоне его нет (можно разрешить загрузку в параметрах)")
        }
        do {
            if settings.videoTarget == .smart {
                try await SmartVideoEncoder.encode(asset: avAsset, destination: outURL, onProgress: onProgress)
            } else {
                try await VideoCompressor.compress(asset: avAsset, destination: outURL, preset: settings.videoTarget.preset, onProgress: onProgress)
            }
            let newBytes = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0
            guard newBytes > 0 else {
                try? FileManager.default.removeItem(at: outURL)
                return .failed("Пустой результат")
            }
            if Double(newBytes) > Double(item.bytes) * (1 - minimumGain) {
                try? FileManager.default.removeItem(at: outURL)
                return .skipped(Pipeline.alreadySmallReason)
            }
            let problems = await Verifier.verifyVideo(source: avAsset, result: outURL)
            if !problems.isEmpty {
                try? FileManager.default.removeItem(at: outURL)
                return .failed("Проверка не пройдена: " + problems.joined(separator: ", "))
            }
            return .staged(url: outURL, newBytes: newBytes)
        } catch {
            try? FileManager.default.removeItem(at: outURL)
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Получение данных из Photos

    private static func writeResource(_ resource: PHAssetResource, to url: URL, allowNetwork: Bool) async throws {
        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = allowNetwork
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: opts) { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }
    }

    private static func requestAVAsset(_ asset: PHAsset, allowNetwork: Bool) async throws -> AVAsset {
        final class AssetBox: @unchecked Sendable { let value: AVAsset; init(_ v: AVAsset) { value = v } }
        let box: AssetBox = try await withCheckedThrowingContinuation { cont in
            let opts = PHVideoRequestOptions()
            opts.isNetworkAccessAllowed = allowNetwork
            opts.deliveryMode = .highQualityFormat
            opts.version = .current
            PHImageManager.default().requestAVAsset(forVideo: asset, options: opts) { avAsset, _, info in
                if let avAsset {
                    cont.resume(returning: AssetBox(avAsset))
                } else if let error = info?[PHImageErrorKey] as? Error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(throwing: CompressionError(message: "видео недоступно"))
                }
            }
        }
        return box.value
    }
}
