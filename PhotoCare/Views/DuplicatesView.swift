import Photos
import SwiftUI

struct DuplicatesView: View {
    @Environment(LibraryStore.self) private var library

    @State private var scan = DuplicateScan()
    @State private var includeSimilar = true
    @State private var level: SimilarityLevel = .normal
    @State private var marked = Set<String>()
    @State private var message: String?
    @State private var preview: PreviewTarget?
    @State private var confirmDelete = false
    @State private var notDuplicateCount = NotDuplicateStore.load().count

    private var markedItems: [MediaItem] {
        scan.groups.flatMap(\.items).filter { marked.contains($0.id) }
    }
    private var markedBytes: Int64 { markedItems.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Искать похожие фото", isOn: $includeSimilar)
                    if includeSimilar {
                        Picker("Строгость", selection: $level) {
                            ForEach(SimilarityLevel.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    scanControl
                } footer: {
                    Text("Точные копии находятся по совпадению содержимого (SHA-256). Похожие фото ищет Apple Vision прямо на устройстве; сравниваются снимки, сделанные рядом по времени. Похожие всегда проверяйте глазами.")
                }

                if let message {
                    Section { Text(message).font(.subheadline) }
                }

                if notDuplicateCount > 0 {
                    Section {
                        HStack {
                            Text("Оставлено как «не дубликаты»: \(notDuplicateCount) \(ruPlural(notDuplicateCount, "снимок", "снимка", "снимков"))")
                                .font(.subheadline)
                            Spacer()
                            Button("Вернуть все") {
                                NotDuplicateStore.reset()
                                notDuplicateCount = 0
                                message = "Пометки сняты. Нажмите «Искать заново», и эти снимки снова участвуют в поиске."
                            }
                            .font(.subheadline)
                        }
                    }
                }

                Section {
                    SavingsRow(kind: .duplicates, title: "Освобождено дубликатами") { n in "удалено \(n) \(ruPlural(n, "файл", "файла", "файлов"))" }
                }

                if scan.groups.contains(where: { $0.kind == .exact }) {
                    Section {
                        Button {
                            for g in scan.groups where g.kind == .exact { selectAllButBest(g) }
                        } label: {
                            Label("Отметить лишние во всех точных копиях", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    } footer: {
                        Text("Точные копии — это побайтово одинаковые файлы, их безопасно удалять. Похожие отмечайте по группам, проверив глазами.")
                    }
                }

                if scan.phase == .done && scan.groups.isEmpty {
                    Section { Text("Дубликатов не найдено 🎉").foregroundStyle(.secondary) }
                }

                ForEach(scan.groups) { group in
                    Section {
                        bestButton(group)
                        notDuplicateButton(group)
                        ForEach(group.items) { item in
                            duplicateRow(item, isBest: item == group.best, group: group)
                        }
                    } header: {
                        Text("\(group.kind == .exact ? "Точные копии" : "Похожие") · \(filesText(group.items.count)) · можно освободить \(group.removableBytes.bytesText)")
                    }
                }
            }
            .fullScreenCover(item: $preview) { t in
                PhotoPreview(items: t.items, start: t.start)
            }
            .navigationTitle("Дубликаты")
            .safeAreaInset(edge: .bottom) {
                if !marked.isEmpty {
                    VStack(spacing: 8) {
                        Text("Отмечено \(marked.count) · освободится \(markedBytes.bytesText)").font(.subheadline.bold())
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("Удалить отмеченные").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    .padding().background(.bar)
                }
            }
            .confirmationDialog(
                "iOS покажет собственное подтверждение. Удалённые файлы пойдут в «Недавно удалённые» на 30 дней.",
                isPresented: $confirmDelete, titleVisibility: .visible
            ) {
                Button("Перейти к удалению (\(marked.count))", role: .destructive) { deleteMarked() }
                Button("Назад", role: .cancel) {}
            }
        }
    }

    @ViewBuilder private var scanControl: some View {
        switch scan.phase {
        case .idle, .done:
            Button {
                marked.removeAll(); message = nil
                scan.start(items: library.items, includeSimilar: includeSimilar, level: level)
            } label: {
                Label(scan.scanned ? "Искать заново" : "Начать поиск", systemImage: "magnifyingglass")
            }
        case .scanning(let text):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: scan.progress)
                Text(text).font(.footnote).foregroundStyle(.secondary)
                Button("Остановить", role: .cancel) { scan.cancel() }.font(.footnote)
            }
        }
    }

    private func duplicateRow(_ item: MediaItem, isBest: Bool, group: DuplicateGroup) -> some View {
        HStack(spacing: 12) {
            Image(systemName: marked.contains(item.id) ? "trash.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(marked.contains(item.id) ? Color.red : Color.secondary)
            AssetThumbnail(asset: item.asset, side: 56)
                .contentShape(Rectangle())
                // Как в «Фото»: нажать и подержать — снимок чуть увеличивается над списком.
                .contextMenu {
                    Button {
                        toggle(item)
                    } label: {
                        Label(marked.contains(item.id) ? "Снять отметку" : "Отметить на удаление",
                              systemImage: marked.contains(item.id) ? "xmark.circle" : "trash")
                    }
                    Button {
                        preview = PreviewTarget(items: group.items, start: item)
                    } label: {
                        Label("Открыть на весь экран", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                } preview: {
                    PeekPreview(item: item)
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.bytes.bytesText).font(.headline)
                    if isBest { Text("лучшее").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(.green.opacity(0.2), in: Capsule()).foregroundStyle(.green) }
                    if item.asset.isFavorite { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink) }
                }
                Text("\(item.resolutionText) · \(item.asset.creationDate?.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier: "ru_RU"))) ?? "без даты")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { toggle(item) }
    }

    /// Кнопка группы: отмечает все копии, кроме лучшей (избранное не трогает); повторное нажатие снимает отметки.
    @ViewBuilder private func bestButton(_ group: DuplicateGroup) -> some View {
        let others = group.items.filter { $0.id != group.best.id && !$0.asset.isFavorite }
        let allMarked = !others.isEmpty && others.allSatisfy { marked.contains($0.id) }
        // Кнопка никогда не «серая»: на нажатие всегда есть видимая реакция.
        Button {
            if others.isEmpty {
                message = "В этой группе нечего отмечать: остальные снимки в избранном, приложение их само не отмечает. Можно отметить вручную."
            } else if allMarked {
                others.forEach { marked.remove($0.id) }
                message = nil
            } else {
                others.forEach { marked.insert($0.id) }
                message = nil
            }
        } label: {
            Label(allMarked ? "Снять отметки" : "Отметить все, кроме лучшего",
                  systemImage: allMarked ? "xmark.circle" : "checkmark.circle")
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderedProminent)
        .tint(allMarked ? .gray : .accentColor)
    }

    /// «Это не дубликаты»: оставляем все снимки группы, в поиск они больше не попадают.
    @ViewBuilder private func notDuplicateButton(_ group: DuplicateGroup) -> some View {
        Button {
            let ids = group.items.map(\.id)
            NotDuplicateStore.add(ids)
            notDuplicateCount = NotDuplicateStore.load().count
            ids.forEach { marked.remove($0) }
            scan.groups.removeAll { $0.id == group.id }
            message = "Группа убрана: все \(group.items.count) \(ruPlural(group.items.count, "снимок остаётся", "снимка остаются", "снимков остаются")), в поиск они больше не попадают."
        } label: {
            Label("Это не дубликаты — оставить все", systemImage: "hand.thumbsup")
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
    }

    private func toggle(_ item: MediaItem) {
        if marked.contains(item.id) { marked.remove(item.id) } else { marked.insert(item.id) }
    }

    private func selectAllButBest(_ group: DuplicateGroup) {
        for it in group.items.dropFirst() where !it.asset.isFavorite { marked.insert(it.id) }
    }

    private func deleteMarked() {
        let assets = markedItems.map(\.asset)
        let ids = Set(markedItems.map(\.id))
        let bytes = markedBytes
        Task {
            do {
                try await LibraryWriter.delete(assets: assets)
                StatsStore.add(.duplicates, bytes: bytes, files: assets.count)
                message = "Удалено: \(assets.count) (\(bytes.bytesText)). Файлы в «Недавно удалённые»; место освободится после очистки этого альбома."
                scan.groups = scan.groups.compactMap { g in
                    let rest = g.items.filter { !ids.contains($0.id) }
                    return rest.count > 1 ? DuplicateGroup(kind: g.kind, items: rest) : nil
                }
                marked.removeAll()
                await library.reload()
            } catch {
                message = "Удаление отменено — ничего не изменилось."
            }
        }
    }
}


/// Что открыть в просмотре: снимки группы и тот, с которого начать.
struct PreviewTarget: Identifiable {
    let items: [MediaItem]
    let start: MediaItem
    var id: String { start.id }
}
