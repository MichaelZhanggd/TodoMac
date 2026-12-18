import Foundation
import Observation
import UserNotifications

@MainActor
protocol NotificationClient {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async throws -> Bool
    func pendingIDs() async -> Set<String>
    func add(id: String, title: String, date: Date) async throws
    func remove(ids: [String])
}

@MainActor
final class SystemNotificationClient: NSObject, NotificationClient, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    func pendingIDs() async -> Set<String> {
        Set(await center.pendingNotificationRequests().map(\.identifier))
    }

    func add(id: String, title: String, date: Date) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = "待办时间到了"
        content.sound = .default
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
        try await center.add(request)
    }

    func remove(ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
}

@MainActor @Observable
final class NotificationCoordinator {
    static let shared = NotificationCoordinator()
    private var revisions: [UUID: Int] = [:]
    private var operation: Task<Void, Never>?
    private let client: NotificationClient
    var permissionDenied = false
    var failureMessage: String?

    init(client: NotificationClient = SystemNotificationClient()) {
        self.client = client
    }

    func sync(_ todo: TodoItem) async {
        let id = todo.id
        let revision = (revisions[id] ?? 0) + 1
        revisions[id] = revision
        guard todo.completedAt == nil, let date = todo.reminderAt, date > .now else {
            client.remove(ids: [id.uuidString])
            return
        }
        let title = todo.title
        let previous = operation
        let task = Task {
            await previous?.value
            await schedule(id: id, title: title, date: date, revision: revision)
        }
        operation = task
        await task.value
    }

    private func schedule(id: UUID, title: String, date: Date, revision: Int) async {
        guard revisions[id] == revision else { return }
        do {
            var status = await client.authorizationStatus()
            if status == .notDetermined {
                status = try await client.requestAuthorization() ? .authorized : .denied
            }
            guard revisions[id] == revision, date > .now else { return }
            guard status == .authorized || status == .provisional else {
                permissionDenied = true
                client.remove(ids: [id.uuidString])
                return
            }
            permissionDenied = false
            try await client.add(id: id.uuidString, title: title, date: date)
            // A cancellation may arrive while the system is adding the request.
            if revisions[id] != revision { client.remove(ids: [id.uuidString]) }
            failureMessage = nil
        } catch {
            if revisions[id] == revision {
                failureMessage = "提醒安排失败：\(error.localizedDescription)"
            }
        }
    }

    func cancel(id: UUID) {
        revisions[id] = (revisions[id] ?? 0) + 1
        client.remove(ids: [id.uuidString])
    }

    func reconcile(_ todos: [TodoItem]) async {
        let wanted = todos.filter { $0.completedAt == nil && ($0.reminderAt ?? .distantPast) > .now }
        let before = revisions
        permissionDenied = await client.authorizationStatus() == .denied
        let pending = await client.pendingIDs()
        let wantedIDs = Set(wanted.map { $0.id.uuidString })
        let obsolete = pending.subtracting(wantedIDs).filter { key in
            guard let id = UUID(uuidString: key) else { return false }
            return revisions[id] == before[id]
        }
        client.remove(ids: Array(obsolete))
        for todo in wanted where todo.modelContext != nil && !todo.isDeleted {
            await sync(todo)
        }
    }
}
