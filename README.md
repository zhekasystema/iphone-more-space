<div align="center">

<img src="docs/icon.png" width="128" alt="Больше места / More Space icon">

# Больше места · More Space

**Освобождает место на iPhone: сжимает фото и видео, находит дубликаты. Всё на устройстве.**<br>
**Frees up space on iPhone: compresses photos and videos and finds duplicates, all on the device.**

![iOS 17+](https://img.shields.io/badge/iOS-17%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange?logo=swift)
![HEIC + HEVC](https://img.shields.io/badge/HEIC%20%2B%20HEVC-on--device-blue)
![Offline](https://img.shields.io/badge/network-none-green)
![License: MIT](https://img.shields.io/badge/license-MIT-lightgrey)

[Русский](#русский) · [English](#english)

</div>

---

## Русский

Бесплатное приложение для iPhone на SwiftUI. Нет серверов, рекламы, подписок и сетевого кода: фото и видео никуда не отправляются. Раньше называлось PhotoCare, поэтому проект и папки называются так же.

### Что умеет

- **Сжатие фото в HEIC.** «Умное сжатие» подбирает качество для каждого снимка: самое низкое, при котором разница с оригиналом не видна на глаз (PSNR яркости ≥ 41 дБ). Есть три готовые степени и свои настройки.
- **Сжатие видео в HEVC.** «Умное сжатие»: HEVC (Main10 для HDR), до 1080p, битрейт по размеру кадра, HDR и звук сохраняются. Например, ролик 17,4 МБ стал 2,8 МБ при качестве уровня ffmpeg crf 28. Есть и размеры как в быстром действии Mac: исходный HEVC, 1080p, 720p, 540p, 480p.
- **Метаданные сохраняются:** дата, GPS, EXIF, MakerNote, ориентация, Display P3, избранное, скрытое, альбомы. Если разрешение не меняется, сохраняются и HDR-карта усиления, и глубина портрета.
- **Безопасная замена.** Копии создаются во временной папке и проверяются: декодирование, размеры, EXIF, GPS, у видео длительность и звук. Вы смотрите «было → стало», сравниваете и отмечаете файлы. Копия сохраняется в «Фото» и сверяется с оригиналом. Только после этого iOS сам спрашивает про удаление, а оригиналы 30 дней лежат в «Недавно удалённых». Можно сохранить копии и оставить оригиналы.
- **Поиск дубликатов.** Точные копии ищутся по SHA-256: сначала отбор по размеру и разрешению, поэтому вся медиатека не читается. Похожие фото ищутся через Apple Vision и dHash среди соседних по времени снимков. Есть кнопки «Отметить все, кроме лучшего» и «Это не дубликаты».
- **Оценка и статистика:** сколько примерно можно освободить и сколько уже освобождено за всё время.

### Ограничения iOS

- Работает только при открытом приложении: фонового сжатия в iOS нет. Во время сжатия экран не гаснет, по завершении приходит уведомление.
- Live Photo, RAW и GIF пропускаются. Если выигрыш меньше 10 %, файл остаётся как есть.
- Место освобождается после очистки «Недавно удалённых».
- Сохранность HDR и Dolby Vision на реальном iPhone пока не проверена. Dolby Vision при сжатии превращается в HLG.

### Установка

Нужен Mac с Xcode 27+ и iPhone на iOS 17+. Хватит бесплатного Apple ID, по шагам — в [INSTALL.md](INSTALL.md).

1. Откройте `PhotoCare.xcodeproj` в Xcode.
2. **Подставьте свою команду:** target PhotoCare → Signing & Capabilities → Team. В репозитории поле `DEVELOPMENT_TEAM` в `project.pbxproj` пустое.
3. Если Xcode пишет, что bundle identifier занят, поменяйте `ru.evgenyfed.photocare` на свой.
4. Выберите свой iPhone и нажмите ▶.

Проверка сборки без подписи:

```bash
xcodebuild -project PhotoCare.xcodeproj -scheme PhotoCare -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
```

### Как устроено

| Что | Где |
|---|---|
| Настройки сжатия | `PhotoCare/Core/Settings.swift` |
| Сжатие фото и видео, проверка результата | `PhotoCare/Core/Compressors.swift`, `SmartPhoto.swift`, `SmartVideo.swift` |
| Прогон, сохранение копий, удаление оригиналов | `PhotoCare/Core/CompressionRun.swift` |
| Поиск дубликатов | `PhotoCare/Core/DuplicateFinder.swift` |
| Экраны | `PhotoCare/Views/` |

### Планы

- **Очистка мусора и данных других приложений**, как в [Mac Cleaner](https://github.com/zhekasystema/mac-cleaner): показать, сколько места занимают данные приложений и что из этого можно безопасно удалить.
- Проверка HDR и Dolby Vision на реальных устройствах.

### О StorageSaver

Перед началом я изучил проект alidiab2/StorageSaver (MIT) и не взял его за основу. Там интерфейс на английском, все фото кодируются в JPEG (хуже HEIC, теряется HDR), нет проверки выигрыша, хешируется вся медиатека, видео уходит в MP4. Код оттуда не использовался.

### Лицензия

[MIT](LICENSE) © 2026 Евгений Федь

---

## English

A free iPhone app built with SwiftUI. No servers, ads, subscriptions or networking code: your photos and videos never leave the device. It used to be called PhotoCare, which is why the project and folders still carry that name.

### Features

- **Photo compression to HEIC.** Smart mode picks the quality for each photo: the lowest one at which the difference from the original is not visible (luma PSNR ≥ 41 dB). Three presets and custom settings are also available.
- **Video compression to HEVC.** Smart mode: HEVC (Main10 for HDR), up to 1080p, bitrate based on frame size, HDR and audio preserved. For example, a 17.4 MB clip became 2.8 MB at quality comparable to ffmpeg crf 28. Mac Quick Action sizes are also available: source HEVC, 1080p, 720p, 540p, 480p.
- **Metadata is preserved:** date, GPS, EXIF, MakerNote, orientation, Display P3, favorites, hidden, albums. If the resolution is unchanged, the HDR gain map and portrait depth are kept too.
- **Safe replacement.** Copies are created in a temporary folder and verified: decoding, dimensions, EXIF, GPS, and for videos duration and audio. You review before/after, compare and pick the files. The copy is saved to Photos and checked against the original. Only then does iOS ask about deletion, and the originals stay in Recently Deleted for 30 days. You can also keep both the copies and the originals.
- **Duplicate finder.** Exact copies are found by SHA-256, pre-filtered by size and resolution so the whole library is not read. Similar photos are found with Apple Vision and dHash among photos taken close in time. Buttons: "Mark all but the best" and "Not duplicates".
- **Estimates and stats:** roughly how much space can be freed and how much has been freed so far.

### iOS limitations

- Works only while the app is open: iOS has no background compression. The screen stays on during compression, and a notification arrives when it finishes.
- Live Photos, RAW and GIF are skipped. Files that would shrink by less than 10% are left as is.
- Space is freed after Recently Deleted is emptied.
- HDR and Dolby Vision preservation has not yet been tested on a real iPhone. Dolby Vision becomes HLG after compression.

### Installation

You need a Mac with Xcode 27+ and an iPhone on iOS 17+. A free Apple ID is enough; step-by-step guide (in Russian) in [INSTALL.md](INSTALL.md).

1. Open `PhotoCare.xcodeproj` in Xcode.
2. **Set your own team:** PhotoCare target → Signing & Capabilities → Team. `DEVELOPMENT_TEAM` in `project.pbxproj` is empty in this repository.
3. If Xcode says the bundle identifier is taken, change `ru.evgenyfed.photocare` to your own.
4. Select your iPhone and press ▶.

### Roadmap

- **Cleaning up junk and data of other apps**, like [Mac Cleaner](https://github.com/zhekasystema/mac-cleaner) does on macOS: show how much space app data takes and what can be safely removed.
- Testing HDR and Dolby Vision on real devices.

### License

[MIT](LICENSE) © 2026 Евгений Федь
