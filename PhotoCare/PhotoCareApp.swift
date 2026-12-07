import SwiftUI

@main
struct PhotoCareApp: App {
    @State private var library = LibraryStore()
    @State private var settings = SettingsStore()

    init() {
        // Остатки прошлых запусков (временные сжатые файлы) не должны занимать место.
        CompressionRun.cleanOldStaging()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(settings)
        }
    }
}
