import AVFoundation
import CoreMedia
import Foundation
import VideoToolbox

/// «Умное сжатие»: HEVC аппаратным кодировщиком с заданным средним битрейтом.
/// Разрешение сохраняется (длинная сторона не больше 1920), звук копируется без перекодирования,
/// HDR (HLG/PQ) остаётся HDR (10 бит, те же цветовые параметры).
enum SmartVideoEncoder {

    private final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

    /// Бит на пиксель за кадр: 0.04 ≈ 2.5 Мбит/с для 1080p30 — заметно меньше пресетов Apple при хорошем качестве.
    static let bitsPerPixel = 0.04

    static func encode(asset: AVAsset, destination: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: destination)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CompressionError(message: "В файле нет видеодорожки")
        }
        let (natural, fps, srcRate, transform, formats) = try await track.load(.naturalSize, .nominalFrameRate, .estimatedDataRate, .preferredTransform, .formatDescriptions)
        let duration = try await asset.load(.duration).seconds
        guard natural.width > 0, natural.height > 0, duration > 0 else {
            throw CompressionError(message: "Не удалось прочитать параметры видео")
        }

        // HDR?
        var isHDR = false
        var colorProps: [String: Any]? = nil
        if let fd = formats.first {
            let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] ?? [:]
            let transfer = ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String
            if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
                || transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
                isHDR = true
                colorProps = [
                    AVVideoColorPrimariesKey: (ext[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String) ?? AVVideoColorPrimaries_ITU_R_2020,
                    AVVideoTransferFunctionKey: transfer ?? AVVideoTransferFunction_ITU_R_2100_HLG,
                    AVVideoYCbCrMatrixKey: (ext[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String) ?? AVVideoYCbCrMatrix_ITU_R_2020,
                ]
            }
        }

        // Размер результата: не больше 1920 по длинной стороне, чётные значения.
        let longSide = max(natural.width, natural.height)
        let k = longSide > 1920 ? 1920 / longSide : 1
        let outW = Int((natural.width * k / 2).rounded()) * 2
        let outH = Int((natural.height * k / 2).rounded()) * 2

        // Битрейт: по размеру кадра, но не больше 70 % исходного.
        let rate = max(fps, 24)
        var bitrate = Double(outW * outH) * Double(min(rate, 60)) * bitsPerPixel
        if srcRate > 0 { bitrate = min(bitrate, Double(srcRate) * 0.7) }
        bitrate = max(bitrate, 400_000)

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: Int(bitrate),
            AVVideoMaxKeyFrameIntervalKey: Int(rate * 2),
            AVVideoAllowFrameReorderingKey: true,
            AVVideoProfileLevelKey: isHDR ? (kVTProfileLevel_HEVC_Main10_AutoLevel as String) : (kVTProfileLevel_HEVC_Main_AutoLevel as String),
        ]
        compression[AVVideoExpectedSourceFrameRateKey] = Int(rate)
        var videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
            AVVideoCompressionPropertiesKey: compression,
        ]
        if let colorProps { videoSettings[AVVideoColorPropertiesKey] = colorProps }

        let reader = try AVAssetReader(asset: asset)
        let pixelFormat = isHDR ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let vOut = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        vOut.alwaysCopiesSampleData = false
        guard reader.canAdd(vOut) else { throw CompressionError(message: "Не удалось прочитать видео") }
        reader.add(vOut)

        let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vIn.expectsMediaDataInRealTime = false
        vIn.transform = transform
        guard writer.canAdd(vIn) else { throw CompressionError(message: "Не удалось настроить кодирование") }
        writer.add(vIn)
        if let meta = try? await asset.load(.metadata) { writer.metadata = meta }

        // Звук копируем как есть.
        var aOut: AVAssetReaderTrackOutput?
        var aIn: AVAssetWriterInput?
        if let audio = try await asset.loadTracks(withMediaType: .audio).first {
            let o = AVAssetReaderTrackOutput(track: audio, outputSettings: nil)
            let hint = try await audio.load(.formatDescriptions).first
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: hint)
            i.expectsMediaDataInRealTime = false
            if reader.canAdd(o), writer.canAdd(i) { reader.add(o); writer.add(i); aOut = o; aIn = i }
        }

        guard reader.startReading() else { throw reader.error ?? CompressionError(message: "Не удалось начать чтение видео") }
        guard writer.startWriting() else { throw writer.error ?? CompressionError(message: "Не удалось начать запись") }
        writer.startSession(atSourceTime: .zero)

        let group = DispatchGroup()
        let cancelled = Box(false)
        func pump(_ out: AVAssetReaderTrackOutput, _ inp: AVAssetWriterInput, label: String, report: Bool) {
            group.enter()
            let q = DispatchQueue(label: "photocare.smart.\(label)")
            // AVFoundation-объекты не помечены Sendable; их использует только эта очередь.
            let outBox = Box(out)
            let inBox = Box(inp)
            inp.requestMediaDataWhenReady(on: q) {
                let out = outBox.value
                let inp = inBox.value
                while inp.isReadyForMoreMediaData {
                    if Task.isCancelled { cancelled.value = true; inp.markAsFinished(); group.leave(); return }
                    if let sample = out.copyNextSampleBuffer() {
                        if report {
                            onProgress(min(1, max(0, CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration)))
                        }
                        if !inp.append(sample) { inp.markAsFinished(); group.leave(); return }
                    } else {
                        inp.markAsFinished(); group.leave(); return
                    }
                }
            }
        }
        pump(vOut, vIn, label: "video", report: true)
        if let aOut, let aIn { pump(aOut, aIn, label: "audio", report: false) }

        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            group.notify(queue: .global()) { c.resume() }
        }

        if cancelled.value || Task.isCancelled {
            reader.cancelReading(); writer.cancelWriting()
            try? FileManager.default.removeItem(at: destination)
            throw CancellationError()
        }
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CompressionError(message: "Ошибка чтения видео") }
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? CompressionError(message: "Не удалось записать видео")
        }
        onProgress(1)
    }
}
