import Photos
import SwiftUI

struct RootView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch library.authStatus {
            case .authorized, .limited:
                MainTabs()
            case .notDetermined:
                AccessView(denied: false)
            default:
                AccessView(denied: true)
            }
        }
        .task {
            if library.hasAccess { await library.reload() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                let before = library.hasAccess
                library.refreshStatus()
                if library.hasAccess && !before { Task { await library.reload() } }
            }
        }
    }
}

struct MainTabs: View {
    @Environment(LibraryStore.self) private var library

    var body: some View {
        TabView {
            CompressView()
                .tabItem { Label("Сжатие", systemImage: "arrow.down.right.and.arrow.up.left") }
            DuplicatesView()
                .tabItem { Label("Дубликаты", systemImage: "square.on.square") }
            MoreView()
                .tabItem { Label("О приложении", systemImage: "info.circle") }
        }
    }
}

struct AccessView: View {
    let denied: Bool
    @Environment(LibraryStore.self) private var library

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "photo.stack")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("Больше места")
                .font(.largeTitle.bold())
            Text(denied
                 ? "Доступ к фото закрыт. Откройте настройки iPhone и выберите для приложения «Больше места» «Все фото» — без этого приложение не сможет ничего сжать."
                 : "Приложение сжимает фото и видео прямо на iPhone, чтобы освободить место, и находит дубликаты.\n\nВсё происходит на устройстве: без серверов, рекламы и отправки снимков в интернет. Оригиналы удаляются только после вашей проверки и подтверждения.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            Spacer()
            if denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Открыть настройки").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button {
                    Task { await library.requestAccess() }
                } label: {
                    Text("Дать доступ к фото").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(24)
    }
}
