import Foundation

/// Прикидка, сколько места освободит сжатие. Это ОЦЕНКА по размеру, разрешению, длительности
/// и текущим параметрам, без реального кодирования; точный выигрыш известен только после сжатия.
enum SavingsEstimate {
    struct Result {
        var photoBytes: Int64 = 0
        var videoBytes: Int64 = 0
        var photoFiles = 0
        var videoFiles = 0
        var bytes: Int64 { photoBytes + videoBytes }
        var files: Int { photoFiles + videoFiles }
    }

    /// Порог из приложения: выигрыш меньше 10 % не стоит замены.
    private static let minimumGain = 0.10

    static func estimate(items: [MediaItem], settings: CompressionSettings) -> Result {
        var r = Result()
        for item in items where !item.isLivePhoto && item.bytes > 0 {
            let saved = item.isVideo ? videoSaved(item, settings) : photoSaved(item, settings)
            guard saved > 0 else { continue }
            if item.isVideo { r.videoBytes += saved; r.videoFiles += 1 } else { r.photoBytes += saved; r.photoFiles += 1 }
        }
        return r
    }

    /// Бит на пиксель у HEIC при данном качестве (грубо, по iPhone-снимкам).
    private static func photoBitsPerPixel(_ quality: Double) -> Double {
        switch quality {
        case ..<0.6: 0.55
        case ..<0.78: 0.85
        default: 1.35
        }
    }

    private static func photoSaved(_ item: MediaItem, _ s: CompressionSettings) -> Int64 {
        var px = Double(item.pixelCount)
        let side = Double(max(item.asset.pixelWidth, item.asset.pixelHeight))
        if s.photoMaxSide.rawValue > 0, side > Double(s.photoMaxSide.rawValue) {
            let k = Double(s.photoMaxSide.rawValue) / side
            px *= k * k
        }
        let bpp = s.level == .smart ? 0.45 : photoBitsPerPixel(s.photoQuality)
        let target = px * bpp / 8
        return gain(old: Double(item.bytes), new: target)
    }

    private static func videoSaved(_ item: MediaItem, _ s: CompressionSettings) -> Int64 {
        let w = Double(item.asset.pixelWidth), h = Double(item.asset.pixelHeight)
        let px = w * h
        let dur = max(item.asset.duration, 0.1)
        let old = Double(item.bytes)
        switch s.videoTarget {
        case .smart:
            let long = max(w, h)
            let k = long > 1920 ? 1920 / long : 1
            let bitrate = max(px * k * k * 30 * SmartVideoEncoder.bitsPerPixel, 400_000)
            return gain(old: old, new: min(old * 0.7, bitrate * dur / 8))
        case .original:
            return gain(old: old, new: old * 0.8)
        case .hd1080, .hd720, .qhd540, .sd480:
            let (tpx, factor): (Double, Double) = switch s.videoTarget {
            case .hd1080: (1920 * 1080, 0.65)
            case .hd720: (1280 * 720, 0.55)
            case .qhd540: (960 * 540, 0.45)
            default: (640 * 480, 0.4)
            }
            return gain(old: old, new: old * min(1, tpx / max(px, 1)) * factor)
        }
    }

    private static func gain(old: Double, new: Double) -> Int64 {
        guard new <= old * (1 - minimumGain) else { return 0 }
        return Int64(old - new)
    }
}
