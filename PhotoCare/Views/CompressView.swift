import Photos
import SwiftUI

struct CompressView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(SettingsStore.self) private var settingsStore

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Всё", photos = "Фото", videos = "Видео"
        var id: String { rawValue }
    }
    enum Sort: String, CaseIterable, Identifiable {
        case sizeDesc = "Сначала крупные", dateDesc = "Сначала новые", dateAsc = "Сначала старые"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var sort: Sort = .sizeDesc
    @State private var minMB = 0
    @State private var showProcessed = false
    @State private var processed = ProcessedStore.load()
    @State private var selection = Set<String>()
    @State private var showOptions = false
    @State private var run: CompressionRun?

    private var visible: [MediaItem] {
        var list = library.items.filter { item in
            switch filter {
            case .all: true
            case .photos: !item.isVideo
            case .videos: item.isVideo
            }
        }
        if !showProcessed { list = list.filter { !processed.contains($0.id) } }
        if minMB > 0 { list = list.filter { $0.bytes >= Int64(minMB) * 1_000_000 } }
        switch sort {
        case .sizeDesc: list.sort { $0.bytes > $1.bytes }
        case .dateDesc: break // уже по убыванию даты
        case .dateAsc: list.reverse()
        }
        return list
    }

    /// Убрать файлы из ленты (они остаются в «уже сжатых»; вернуть — переключателем).
    private func hide(_ ids: [String]) {
        ProcessedStore.add(ids)
        processed = ProcessedStore.load()
        selection.subtract(ids)
    }

    private var estimate: SavingsEstimate.Result {
        SavingsEstimate.estimate(items: library.items.filter { !processed.contains($0.id) }, settings: settingsStore.settings)
    }

    private var hiddenCount: Int {
        library.items.filter { processed.contains($0.id) }.count
    }

    private var selectedItems: [MediaItem] {
        library.items.filter { selection.contains($0.id) }
    }
    private var batchLimit: Int { max(1, settingsStore.settings.maxBatch) }
    /// Видео греют телефон: в одной пачке их не больше 50, даже если лимит пачки больше.
    private var videoLimit: Int { min(batchLimit, 50) }
    private var selectedVideoCount: Int { selectedItems.filter(\.isVideo).count }

    /// Берёт элементы по порядку, пока не упрёмся в общий лимит или лимит видео.
    private func capped(_ list: [MediaItem]) -> Set<String> {
        var ids = Set<String>(); var videos = 0
        for item in list {
            if ids.count >= batchLimit { break }
            if item.isVideo { if videos >= videoLimit { continue }; videos += 1 }
            ids.insert(item.id)
        }
        return ids
    }
    private var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        NavigationStack {
            let items = visible
            List {
                Section {
                    storageHeader
                }
                Section {
                    Picker("Показать", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        Menu {
                            Picker("Порядок", selection: $sort) {
                                ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                            }
                        } label: {
                            Label(sort.rawValue, systemImage: "arrow.up.arrow.down")
                        }
                        Spacer()
                        Menu {
                            Picker("Размер от", selection: $minMB) {
                                Text("Любой размер").tag(0)
                                Text("от 5 МБ").tag(5)
                                Text("от 20 МБ").tag(20)
                                Text("от 100 МБ").tag(100)
                            }
                        } label: {
                            Label(minMB == 0 ? "Любой размер" : "от \(minMB) МБ", systemImage: "line.3.horizontal.decrease")
                        }
                    }
                    .font(.subheadline)
                    Toggle("Показывать уже сжатые", isOn: $showProcessed)
                        .font(.subheadline)
                    if !showProcessed, hiddenCount > 0 {
                        Text("Скрыто уже сжатых: \(hiddenCount)")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    if library.isLoading && library.items.isEmpty {
                        HStack { ProgressView(); Text("Читаю медиатеку…").foregroundStyle(.secondary) }
                    } else if items.isEmpty {
                        Text("Ничего не найдено").foregroundStyle(.secondary)
                    }
                    ForEach(items) { item in
                        Button {
                            if selection.contains(item.id) { selection.remove(item.id) } else if selection.count < batchLimit && (!item.isVideo || selectedVideoCount < videoLimit) { selection.insert(item.id) }
                        } label: {
                            MediaRow(item: item, selected: selection.contains(item.id))
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button { hide([item.id]) } label: { Label("Скрыть", systemImage: "eye.slash") }
                                .tint(.gray)
                        }
                        .contextMenu {
                            Button { hide([item.id]) } label: { Label("Скрыть из списка", systemImage: "eye.slash") }
                        }
                    }
                } header: {
                    Text("\(items.count) \(ruPlural(items.count, "объект", "объекта", "объектов"))")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Сжатие")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("Выбрать самые крупные (до \(batchLimit))") {
                            selection = capped(items.sorted { $0.bytes > $1.bytes })
                        }
                        Button("Выбрать показанное (до \(batchLimit))") { selection = capped(items) }
                        Button("Скрыть выбранные из списка") { hide(Array(selection)) }
                            .disabled(selection.isEmpty)
                        Button("Снять выбор", role: .destructive) { selection.removeAll() }
                    } label: {
                        Label("Выбор", systemImage: "checkmark.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showOptions = true } label: { Label("Степень сжатия", systemImage: "slider.horizontal.3") }
                }
            }
            .onAppear { processed = ProcessedStore.load() }
            .refreshable { await library.reload() }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .sheet(isPresented: $showOptions) {
                OptionsView()
            }
            .fullScreenCover(item: $run, onDismiss: {
                Task { await library.reload() }
            }) { run in
                RunView(run: run) {
                    processed = ProcessedStore.load()
                    selection.subtract(run.rows.filter { $0.state == .replaced || $0.state == .kept || processed.contains($0.id) }.map(\.id))
                    self.run = nil
                }
            }
        }
    }

    private var storageHeader: some View {
        let free = StorageInfo.freeBytes()
        let total = StorageInfo.totalBytes()
        let media = library.items.reduce(Int64(0)) { $0 + $1.bytes }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Свободно").foregroundStyle(.secondary)
                Spacer()
                Text("\(free.bytesText) из \(total.bytesText)").bold()
            }
            if total > 0 {
                ProgressView(value: Double(total - free), total: Double(total))
            }
            HStack {
                Text("Фото и видео в медиатеке").foregroundStyle(.secondary)
                Spacer()
                Text(media.bytesText)
            }
            .font(.subheadline)
            Text("Степень сжатия: \(settingsStore.settings.level.title)")
                .font(.footnote).foregroundStyle(.secondary)
            Divider()
            let est = estimate
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Можно освободить примерно")
                    Spacer()
                    Text("≈ \(est.bytes.bytesText)").bold()
                }
                Text(est.files == 0
                     ? "Подходящих файлов не нашлось."
                     : "видео ≈ \(est.videoBytes.bytesText) (\(est.videoFiles)), фото ≈ \(est.photoBytes.bytesText) (\(est.photoFiles)). Оценка по текущим параметрам: точно будет известно после сжатия.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            Divider()
            SavingsRow(kind: .compression, title: "Освобождено сжатием") { n in "заменено \(n) \(ruPlural(n, "файл", "файла", "файлов"))" }
                .font(.subheadline)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if !selection.isEmpty {
                HStack {
                    Text("Выбрано \(selection.count) из \(batchLimit) · \(selectedBytes.bytesText)")
                        .font(.subheadline.bold())
                    Spacer()
                    if selection.count >= batchLimit {
                        Text("Лимит пачки").font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
            Button {
                run = CompressionRun(items: Array(selectedItems.prefix(batchLimit)), settings: settingsStore.settings)
            } label: {
                Text(selection.isEmpty ? "Выберите фото и видео" : "Сжать выбранное")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(selection.isEmpty)
        }
        .padding()
        .background(.bar)
    }
}

struct MediaRow: View {
    let item: MediaItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            AssetThumbnail(asset: item.asset)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.bytes > 0 ? item.bytes.bytesText : "размер неизвестен")
                    .font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                if item.isLivePhoto {
                    Text("Live Photo — будет пропущено").font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        var parts = [item.resolutionText]
        if item.isVideo { parts.append(durationText(item.asset.duration)) }
        if let d = item.asset.creationDate {
            parts.append(d.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "ru_RU"))))
        }
        return parts.joined(separator: " · ")
    }
}
