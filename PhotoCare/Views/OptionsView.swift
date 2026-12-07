import SwiftUI

struct OptionsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    ForEach(CompressionLevel.allCases) { level in
                        Button {
                            store.settings.level = level
                        } label: {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(level.title).foregroundStyle(.primary)
                                    Text(level.detail).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if store.settings.level == level {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Степень сжатия")
                }

                if store.settings.level == .smart {
                    Section {
                        Picker("Разрешение фото", selection: $store.settings.smartMaxSide) {
                            ForEach(PhotoMaxSide.allCases) { Text($0.title).tag($0) }
                        }
                    } footer: {
                        Text("Фото больше этого размера уменьшаются: на экране телефона и в мессенджерах разницы нет, а места уходит в разы меньше. «Не менять» оставит исходные пиксели.")
                    }
                }

                if store.settings.level == .custom {
                    Section("Фото") {
                        VStack(alignment: .leading) {
                            Text("Качество HEIC: \(Int(store.settings.customPhotoQuality * 100)) %")
                            Slider(value: $store.settings.customPhotoQuality, in: 0.3...0.95, step: 0.05)
                        }
                        Picker("Разрешение", selection: $store.settings.customMaxSide) {
                            ForEach(PhotoMaxSide.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }

                Section {
                    ForEach(VideoTarget.allCases) { target in
                        Button {
                            store.settings.videoTarget = target
                        } label: {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(target.title).foregroundStyle(.primary)
                                    Text(target.detail).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if store.settings.videoTarget == target {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Видео: размер")
                } footer: {
                    Text("«Умное сжатие» кодирует HEVC с подобранным битрейтом и сохраняет HDR. Остальные режимы — те же, что в быстром действии Mac «Кодировать выбранные видеофайлы»: HDR сохраняется в режимах HEVC, в 720p и меньше видео становится обычным (SDR). Степень сжатия выше относится только к фото. Видео, которое уже меньше выбранного размера, не растягивается.")
                }

                Section {
                    Picker("Файлов за раз", selection: $store.settings.maxBatch) {
                        ForEach([5, 10, 20, 30, 50, 100, 200, 500], id: \.self) { n in
                            Text(n == 50 ? "50 (рекомендовано для видео)" : n == 500 ? "500 (рекомендовано для фото)" : "\(n)").tag(n)
                        }
                    }
                } header: {
                    Text("Размер пачки")
                } footer: {
                    Text("Фото сжимаются быстро — для них подойдут 100–500 за раз. Видео сильно греют телефон, поэтому в одной пачке их не больше 50, даже если лимит больше. Большие пачки держите на зарядке, экран не гасите.")
                }

                Section {
                    Toggle("Сжимать скриншоты (PNG)", isOn: $store.settings.includePNG)
                    Toggle("Скачивать оригиналы из iCloud", isOn: $store.settings.allowNetwork)
                } header: {
                    Text("Дополнительно")
                } footer: {
                    Text("Если в «Фото» включена «Оптимизация хранилища», часть оригиналов лежит только в iCloud. С выключенным переключателем такие файлы пропускаются; с включённым — приложение скачает их (нужен интернет, это расходует трафик). В iCloud ничего не отправляется.")
                }

                Section("Что сохраняется всегда") {
                    Label("Дата и время съёмки", systemImage: "checkmark.circle")
                    Label("Место съёмки (GPS) и EXIF", systemImage: "checkmark.circle")
                    Label("Избранное, скрытое, альбомы", systemImage: "checkmark.circle")
                    Label("Цвет Display P3, ориентация, HDR-карта и глубина портрета (если разрешение не меняется)", systemImage: "checkmark.circle")
                }
                .font(.subheadline)
            }
            .navigationTitle("Степень сжатия")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
    }
}
