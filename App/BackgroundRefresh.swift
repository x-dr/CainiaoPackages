import Foundation
import BackgroundTasks
import UserNotifications

/// 后台定时刷新：系统调度（约 30 分钟起，不保证准时），
/// 发现新到站/新取件码时发本地通知。
enum BackgroundRefresh {
    static let taskID = "com.example.cainiaopackages.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            schedule()
            let work = Task {
                let ok = await PackageStore.backgroundCheck()
                refresh.setTaskCompleted(success: ok)
            }
            refresh.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
