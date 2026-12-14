import SwiftUI
import UserNotifications

@main
struct CainiaoPackagesApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        BackgroundRefresh.register()
    }

    var body: some Scene {
        WindowGroup {
            PackageListView()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                BackgroundRefresh.schedule()
            } else if phase == .active {
                Task { @MainActor in PackageStore.republishWidgetCache() }
            }
        }
    }
}
