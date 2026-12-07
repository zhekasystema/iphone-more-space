import SwiftUI

struct MoreView: View {
    @State private var confirmReset = false
    @AppStorage(StatsStore.key(.compression, "bytes")) private var cBytes = 0
    @AppStorage(StatsStore.key(.compression, "files")) private var cFiles = 0
    @AppStorage(StatsStore.key(.duplicates, "bytes")) private var dBytes = 0
    @AppStorage(StatsStore.key(.duplicates, "files")) private var dFiles = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SavingsRow(kind: .compression, title: "Сжатие") { n in "заменено \(n) \(ruPlural(n, "файл", "файла", "файлов"))" }
                    SavingsRow(kind: .duplicates, title: "Дубликаты") { n in "удалено \(n) \(ruPlural(n, "файл", "файла", "файлов"))" }
                    HStack { Text("Итого").bold(); Spacer(); Text(Int64(cBytes + dBytes).bytesText).bold() }
                    if cFiles + dFiles > 0 {
                        Button("Сбросить статистику", role: .destructive) { confirmReset = true }
                    }
                } header: {
                    Text("Сэкономлено за всё время")
                } footer: {
                    Text("Считаются файлы, оригиналы которых вы удалили. Место на iPhone освободится, когда вы очистите «Недавно удалённые» в «Фото». Сохранённые копии при «оригиналы оставить» сюда не входят.")
                }
                .confirmationDialog("Обнулить счётчики?", isPresented: $confirmReset, titleVisibility: .visible) {
                    Button("Сбросить", role: .destructive) { StatsStore.reset() }
                    Button("Отмена", role: .cancel) {}
                }

                Section("Как это работает") {
                    Label("Выберите фото и видео, задайте степень сжатия — приложение создаст сжатые версии во временной папке. Оригиналы в этот момент не затрагиваются.", systemImage: "1.circle")
                    Label("Проверьте результат: «было → стало», сравнение оригинала и копии. Любой файл можно исключить.", systemImage: "2.circle")
                    Label("Подтвердите замену. Копия сохраняется в «Фото» с той же датой, местом и альбомами, приложение сверяет её с оригиналом, и только потом iOS сам спрашивает, удалять ли оригинал.", systemImage: "3.circle")
                    Label("Оригиналы попадают в «Недавно удалённые» на 30 дней. Место освободится, когда вы очистите этот альбом.", systemImage: "4.circle")
                }
                .font(.subheadline)

                Section("Приватность") {
                    Text("Все операции выполняются на iPhone. В приложении нет сетевого кода, серверов, аналитики, рекламы и подписок. Фото никуда не отправляются.")
                        .font(.subheadline)
                }

                Section("Ограничения iOS — честно") {
                    Text("Сжатие идёт, только пока приложение открыто и экран включён. iOS не позволяет приложениям сторонних разработчиков перекодировать медиатеку в фоне или по расписанию, поэтому «автоматического сжатия» здесь нет.")
                    Text("Live Photo пропускаются: при пересохранении исчезло бы движение. RAW, GIF и другие форматы тоже пропускаются.")
                    Text("Если файл уже хорошо сжат (выигрыш меньше 10 %), он остаётся как есть.")
                    Text("Отредактированные в «Фото» снимки сохраняются уже с применёнными правками; возможность отменить правки теряется.")
                    Text("Приложение, установленное через бесплатный Apple ID, перестаёт запускаться через 7 дней — его нужно заново установить из Xcode. Библиотека фото при этом не страдает.")
                }
                .font(.subheadline)

                Section("Версия") {
                    LabeledContent("Больше места", value: "1.0")
                }
            }
            .navigationTitle("О приложении")
        }
    }
}
