import AVKit
import Photos
import SwiftUI

extension CompressionRun: Identifiable {}

struct RunView: View {
    let run: CompressionRun
    let onClose: () -> Void

    @State private var confirmReplace = false
    @State private var confirmDiscard = false
    @State private var compare: CompressionRun.Row?

    var body: some View {
        NavigationStack {
            Group {
                switch run.phase {
                case .running: runningView
                case .review: reviewView
                case .applying: applyingView
                case .finished: finishedView
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
        }
        .onAppear { run.start() }
        .sheet(item: $compare) { row in CompareView(row: row) }
    }

    private var title: String {
        switch run.phase {
        case .running: "Сжатие"
        case .review: "Проверка результата"
        case .applying: "Сохранение"
        case .finished: "Готово"
        }
    }

    // MARK: Идёт сжатие

    private var runningView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView(value: Double(run.processed), total: Double(max(run.rows.count, 1)))
                .padding(.horizontal, 32)
            Text("\(run.processed) из \(run.rows.count)")
                .font(.title2.bold())
            Text(run.currentName)
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            if run.currentIsVideo {
                VStack(spacing: 4) {
                    ProgressView(value: run.itemProgress)
                    Text("Видео: \(Int(run.itemProgress * 100)) %")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 32)
            }
            Text("Оригиналы пока не затронуты: сжатые копии создаются во временной папке приложения.\nНе блокируйте телефон и не сворачивайте приложение — iOS не даёт сжимать в фоне.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Button(role: .cancel) { run.stop() } label: {
                Text("Остановить после текущего").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).controlSize(.large)
            .padding()
        }
    }

    // MARK: Проверка

    private var reviewView: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    summaryRow("Было", run.selectedOriginalBytes.bytesText)
                    summaryRow("Стало", run.selectedNewBytes.bytesText)
                    summaryRow("Экономия", "\(run.selectedSaved.bytesText) (\(percentText(saved: run.selectedSaved, of: run.selectedOriginalBytes)))", bold: true)
                } header: {
                    Text("Выбрано \(run.selectedReady.count) из \(run.readyRows.count)")
                } footer: {
                    Text("Нажмите на файл, чтобы сравнить оригинал и сжатую версию. Уберите галочку у тех, которые заменять не нужно.")
                }

                if !run.readyRows.isEmpty {
                    Section("Готово к замене") {
                        ForEach(run.rows.indices.filter { run.rows[$0].state == .ready }, id: \.self) { i in
                            readyRow(i)
                        }
                    }
                }
                let notDone = run.rows.filter {
                    switch $0.state { case .skipped, .failed: true; default: false }
                }
                if !notDone.isEmpty {
                    Section("Пропущено или не удалось (\(notDone.count))") {
                        ForEach(notDone) { row in
                            HStack(spacing: 12) {
                                AssetThumbnail(asset: row.item.asset, side: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.item.filename).font(.subheadline).lineLimit(1)
                                    Text(reason(row.state)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            VStack(spacing: 10) {
                if run.selectedReady.isEmpty {
                    Button { finishWithoutApply() } label: { Text("Закрыть").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Button { confirmReplace = true } label: {
                        Text("Заменить оригиналы (\(run.selectedReady.count))").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    Button {
                        Task { await run.apply(deleteOriginals: false) }
                    } label: {
                        Text("Сохранить копии, оригиналы оставить").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                    Button("Отменить всё", role: .destructive) { confirmDiscard = true }
                        .font(.subheadline)
                }
            }
            .padding()
            .background(.bar)
        }
        .confirmationDialog(
            "Сжатые копии будут сохранены в медиатеку, затем iOS попросит подтвердить удаление \(run.selectedReady.count) \(ruPlural(run.selectedReady.count, "оригинала", "оригиналов", "оригиналов")). Они уйдут в «Недавно удалённые» на 30 дней — оттуда их можно вернуть.",
            isPresented: $confirmReplace, titleVisibility: .visible
        ) {
            Button("Сохранить копии и запросить удаление") {
                Task { await run.apply(deleteOriginals: true) }
            }
            Button("Назад", role: .cancel) {}
        }
        .confirmationDialog("Все сжатые файлы будут удалены, в медиатеке ничего не изменится.", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Отменить всё", role: .destructive) { finishWithoutApply() }
            Button("Назад", role: .cancel) {}
        }
    }

    private func readyRow(_ i: Int) -> some View {
        let row = run.rows[i]
        return HStack(spacing: 12) {
            Button {
                run.rows[i].include.toggle()
            } label: {
                Image(systemName: run.rows[i].include ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(run.rows[i].include ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            Button { compare = row } label: {
                HStack(spacing: 12) {
                    AssetThumbnail(asset: row.item.asset, side: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(row.item.bytes.bytesText) → \(row.newBytes.bytesText)")
                            .font(.subheadline.bold())
                        Text("−\(row.saved.bytesText) (\(percentText(saved: row.saved, of: row.item.bytes)))")
                            .font(.caption).foregroundStyle(.green)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func summaryRow(_ k: String, _ v: String, bold: Bool = false) -> some View {
        HStack {
            Text(k)
            Spacer()
            Text(v).fontWeight(bold ? .bold : .regular).foregroundStyle(bold ? .green : .primary)
        }
    }

    private func reason(_ s: CompressionRun.RowState) -> String {
        switch s {
        case .skipped(let r), .failed(let r): r
        default: ""
        }
    }

    private func finishWithoutApply() {
        run.cleanup()
        onClose()
    }

    // MARK: Применение

    private var applyingView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView(value: Double(run.applyProgress), total: Double(max(run.applyTotal, 1)))
                .padding(.horizontal, 32)
            Text("Сохраняю и проверяю копии: \(run.applyProgress) из \(run.applyTotal)")
                .font(.headline)
            Text("Если появится системный запрос на удаление оригиналов — прочитайте его и подтвердите, только если согласны.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 32)
            Spacer()
        }
    }

    // MARK: Итог

    private var finishedView: some View {
        List {
            Section("Итог") {
                summaryRow("Заменено оригиналов", "\(run.replacedRows.count)")
                summaryRow("Сжато до", run.replacedRows.reduce(Int64(0)) { $0 + $1.newBytes }.bytesText)
                summaryRow("Освобождено после очистки корзины", run.replacedSaved.bytesText, bold: true)
                if !run.keptRows.isEmpty {
                    summaryRow("Копий с сохранёнными оригиналами", "\(run.keptRows.count)")
                }
                if run.failedCount > 0 {
                    summaryRow("С ошибкой", "\(run.failedCount)")
                }
            }
            if let msg = run.message {
                Section { Text(msg).font(.subheadline) }
            }
            Section("Место на iPhone") {
                summaryRow("Свободно до", run.freeBefore.bytesText)
                summaryRow("Свободно сейчас", run.freeAfter.bytesText)
            }
            Section {
                Text("Пока оригиналы лежат в «Недавно удалённые», место не освобождается. Откройте «Фото» → «Альбомы» → «Недавно удалённые» → «Выбрать» → «Удалить все», когда убедитесь, что всё в порядке.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            let problems = run.rows.filter { if case .failed = $0.state { return true } else { return false } }
            if !problems.isEmpty {
                Section("Что не получилось") {
                    ForEach(problems) { row in
                        VStack(alignment: .leading) {
                            Text(row.item.filename).font(.subheadline)
                            Text(reason(row.state)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Button { onClose() } label: { Text("Закрыть").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - Сравнение

struct CompareView: View {
    let row: CompressionRun.Row
    @Environment(\.dismiss) private var dismiss
    @State private var showCompressed = true
    @State private var originalImage: UIImage?
    @State private var compressedImage: UIImage?
    @State private var originalPlayer: AVPlayer?
    @State private var compressedPlayer: AVPlayer?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Версия", selection: $showCompressed) {
                    Text("Оригинал · \(row.item.bytes.bytesText)").tag(false)
                    Text("Сжатое · \(row.newBytes.bytesText)").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                ZStack {
                    Color.black
                    if row.item.isVideo {
                        if let p = showCompressed ? compressedPlayer : originalPlayer {
                            VideoPlayer(player: p).id(showCompressed)
                        } else { ProgressView().tint(.white) }
                    } else {
                        if let img = showCompressed ? compressedImage : originalImage {
                            Image(uiImage: img).resizable().scaledToFit()
                        } else { ProgressView().tint(.white) }
                    }
                }
                Text("Экономия \(row.saved.bytesText) (\(percentText(saved: row.saved, of: row.item.bytes)))")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }
            .navigationTitle(row.item.filename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .task { await load() }
        .onChange(of: showCompressed) { _, _ in
            originalPlayer?.pause(); compressedPlayer?.pause()
        }
        .onDisappear { originalPlayer?.pause(); compressedPlayer?.pause() }
    }

    private func load() async {
        // Без этого звук подчиняется переключателю «Без звука» и может не воспроизводиться.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let url = row.stagedURL {
            if row.item.isVideo {
                compressedPlayer = AVPlayer(url: url)
            } else {
                compressedImage = await Task.detached { Self.downsample(url: url) }.value
            }
        }
        if row.item.isVideo {
            let opts = PHVideoRequestOptions()
            opts.deliveryMode = .highQualityFormat
            originalPlayer = await withCheckedContinuation { cont in
                PHImageManager.default().requestPlayerItem(forVideo: row.item.asset, options: opts) { item, _ in
                    cont.resume(returning: item.map { AVPlayer(playerItem: $0) })
                }
            }
        } else {
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            let side = UIScreen.main.bounds.width * UIScreen.main.scale
            originalImage = await withCheckedContinuation { cont in
                PHImageManager.default().requestImage(for: row.item.asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: opts) { img, _ in
                    cont.resume(returning: img)
                }
            }
        }
    }

    nonisolated private static func downsample(url: URL) -> UIImage? {
        let side = 2000
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
