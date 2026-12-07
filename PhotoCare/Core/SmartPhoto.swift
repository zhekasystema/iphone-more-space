import CoreGraphics
import Foundation
import ImageIO

/// Умное сжатие фото: для каждого снимка подбирается самое низкое качество HEIC,
/// при котором результат ещё почти неотличим от оригинала (по PSNR яркости).
/// Простые кадры (небо, стены) ужимаются сильно, детальные — бережно.
enum SmartPhoto {
    /// Порог схожести, дБ. 40 и выше — разницу глазом не найти даже при увеличении.
    static let targetPSNR = 41.0
    static let minQuality = 0.25
    static let maxQuality = 0.90

    struct Result {
        var width: Int
        var height: Int
        var quality: Double
        var psnr: Double
    }

    static func compress(source: URL, destination: URL, maxSide: Int, target: Double = targetPSNR) throws -> Result {
        let srcOpts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(source as CFURL, srcOpts), CGImageSourceGetCount(src) >= 1 else {
            throw CompressionError(message: "Не удалось открыть изображение")
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
        let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let resize = maxSide > 0 && max(w, h) > maxSide

        // Эталон: то, с чем сравниваем результат (в тех же пикселях, что и на выходе).
        let reference: CGImage?
        if resize {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSide,
            ]
            reference = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        } else {
            reference = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        }
        guard let reference, let refGray = LumaPlane(reference) else {
            throw CompressionError(message: "Не удалось прочитать пиксели")
        }

        let tmp = destination.deletingLastPathComponent()
            .appendingPathComponent("probe-\(UUID().uuidString).heic")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Проба качества: кодируем во временный файл, декодируем, сравниваем.
        func probe(_ q: Double) throws -> (psnr: Double, size: (Int, Int)) {
            try? FileManager.default.removeItem(at: tmp)
            let size = try ImageCompressor.compress(source: source, destination: tmp, quality: q, maxSide: maxSide)
            guard let rs = CGImageSourceCreateWithURL(tmp as CFURL, srcOpts),
                  let img = CGImageSourceCreateImageAtIndex(rs, 0, srcOpts),
                  let plane = LumaPlane(img, width: refGray.width, height: refGray.height) else {
                throw CompressionError(message: "Не удалось прочитать результат пробы")
            }
            return (refGray.psnr(against: plane), (size.width, size.height))
        }

        // Двоичный поиск самого низкого качества, удовлетворяющего порогу.
        var lo = minQuality, hi = maxQuality
        var best: (q: Double, psnr: Double)?
        for _ in 0..<5 {
            let mid = (lo + hi) / 2
            let r = try probe(mid)
            if r.psnr >= target { best = (mid, r.psnr); hi = mid } else { lo = mid }
        }
        let chosen = best?.q ?? maxQuality
        // Финальный проход пишет настоящий файл.
        let size = try ImageCompressor.compress(source: source, destination: destination, quality: chosen, maxSide: maxSide)
        return Result(width: size.width, height: size.height, quality: chosen, psnr: best?.psnr ?? 0)
    }
}

/// Яркость снимка в 8 битах для сравнения.
struct LumaPlane {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init?(_ image: CGImage, width: Int? = nil, height: Int? = nil) {
        let w = width ?? image.width
        let h = height ?? image.height
        guard w > 0, h > 0 else { return nil }
        let space = CGColorSpaceCreateDeviceGray()
        var buf = [UInt8](repeating: 0, count: w * h)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.width = w
        self.height = h
        self.pixels = buf
    }

    func psnr(against other: LumaPlane) -> Double {
        guard pixels.count == other.pixels.count, !pixels.isEmpty else { return 0 }
        var sum: UInt64 = 0
        pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in
                for i in 0..<a.count {
                    let d = Int32(a[i]) - Int32(b[i])
                    sum += UInt64(d * d)
                }
            }
        }
        if sum == 0 { return 99 }
        let mse = Double(sum) / Double(pixels.count)
        return 10 * log10(255.0 * 255.0 / mse)
    }
}
