import AVFoundation
import Foundation

enum CompressionLevel: String, CaseIterable, Identifiable, Codable {
    case smart, gentle, balanced, maximum, custom
    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: "Умное сжатие (рекомендуется)"
        case .gentle: "Бережно"
        case .balanced: "Баланс"
        case .maximum: "Максимум экономии"
        case .custom: "Свои настройки"
        }
    }

    var detail: String {
        switch self {
        case .smart: "Для каждого фото подбирается своё качество HEIC: простые кадры ужимаются сильно, детальные — бережно. Разница с оригиналом на глаз не видна, даже при увеличении. Дата, место и метаданные сохраняются."
        case .gentle: "Фото HEIC с высоким качеством. Заметной разницы нет, экономия умеренная."
        case .balanced: "Фото HEIC, качество чуть ниже. Лучший выбор для большинства."
        case .maximum: "Фото ужимаются до 3072 px по длинной стороне. Максимум места, но детали теряются."
        case .custom: "Качество и разрешение фото — по вашему выбору."
        }
    }
}

/// Размер видео — как в быстром действии Finder «Кодировать выбранные видеофайлы» на Mac:
/// тот же движок (AVAssetExportSession) и те же пресеты.
enum VideoTarget: String, CaseIterable, Identifiable, Codable {
    case smart, original, hd1080, hd720, qhd540, sd480
    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: "Умное сжатие (рекомендуется)"
        case .original: "Исходный размер (HEVC)"
        case .hd1080: "1080p (HEVC)"
        case .hd720: "720p"
        case .qhd540: "540p"
        case .sd480: "480p"
        }
    }

    var detail: String {
        switch self {
        case .smart: "Разрешение сохраняется (4K уменьшается до 1080p), битрейт подбирается по размеру кадра. Обычно в 2–4 раза меньше при хорошем качестве; HDR сохраняется."
        case .original: "Качество почти не меняется, экономия небольшая."
        case .hd1080: "Хорошее качество; у видео 4K экономия большая, у Full HD — заметная."
        case .hd720: "Экономия примерно вдвое, на экране телефона разница почти не видна."
        case .qhd540: "Сильное сжатие, экономия до 70 %."
        case .sd480: "Максимальное сжатие, заметно потеряется чёткость."
        }
    }

    var preset: String {
        switch self {
        case .smart, .original: AVAssetExportPresetHEVCHighestQuality
        case .hd1080: AVAssetExportPresetHEVC1920x1080
        case .hd720: AVAssetExportPreset1280x720
        case .qhd540: AVAssetExportPreset960x540
        case .sd480: AVAssetExportPreset640x480
        }
    }
}

enum PhotoMaxSide: Int, CaseIterable, Identifiable, Codable {
    case original = 0, s3072 = 3072, s2560 = 2560, s2048 = 2048, s1920 = 1920, s1080 = 1080
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .original: "Не менять разрешение"
        case .s3072: "До 3072 px"
        case .s2560: "До 2560 px"
        case .s2048: "До 2048 px"
        case .s1920: "До 1920 px (Full HD)"
        case .s1080: "До 1080 px"
        }
    }
}

struct CompressionSettings: Codable, Equatable {
    var level: CompressionLevel = .smart
    var smartMaxSide: PhotoMaxSide = .s2560
    var customPhotoQuality: Double = 0.7
    var customMaxSide: PhotoMaxSide = .original
    var videoTarget: VideoTarget = .smart
    var includePNG: Bool = true
    var allowNetwork: Bool = false
    /// Максимум файлов за один проход (нагрев и время).
    var maxBatch: Int = 20

    var photoQuality: Double {
        switch level {
        case .smart: 0.70 // для оценки; реальное качество подбирается по каждому фото
        case .gentle: 0.85
        case .balanced: 0.70
        case .maximum: 0.55
        case .custom: customPhotoQuality
        }
    }

    var photoMaxSide: PhotoMaxSide {
        switch level {
        case .smart: smartMaxSide
        case .gentle, .balanced: .original
        case .maximum: .s3072
        case .custom: customMaxSide
        }
    }

}

@MainActor @Observable
final class SettingsStore {
    private static let key = "photocare.compression.settings.v2"

    var settings: CompressionSettings {
        didSet { save() }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(CompressionSettings.self, from: data) {
            settings = decoded
        } else {
            settings = CompressionSettings()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
