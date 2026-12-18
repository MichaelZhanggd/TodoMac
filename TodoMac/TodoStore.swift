import Foundation
import SwiftData

@MainActor
final class TodoStore {
    enum StoreError: LocalizedError {
        case emptyTitle
        case emptyListName
        var errorDescription: String? {
            switch self {
            case .emptyTitle: return "请输入待办标题"
            case .emptyListName: return "请输入清单名称"
            }
        }
    }

    let context: ModelContext
    private let notifications: NotificationCoordinator?
    private weak var undoManager: UndoManager?
    private let onUndoError: ((Error) -> Void)?

    init(context: ModelContext, notifications: NotificationCoordinator? = nil, undoManager: UndoManager? = nil, onUndoError: ((Error) -> Void)? = nil) {
        context.autosaveEnabled = false
        self.context = context
        self.notifications = notifications
        self.undoManager = undoManager
        self.onUndoError = onUndoError
    }

    func lists() throws -> [TodoList] {
        try context.fetch(FetchDescriptor<TodoList>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    func allTodos() throws -> [TodoItem] {
        try context.fetch(FetchDescriptor<TodoItem>())
    }

    func todos(in list: TodoList) throws -> [TodoItem] {
        try allTodos().filter { $0.list?.id == list.id }
    }

    func ensureDefaultList() throws {
        if try lists().isEmpty {
            _ = try createList(name: "我的清单")
        }
    }

    @discardableResult
    func createList(name: String, iconName: String? = nil) throws -> TodoList {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw StoreError.emptyListName }
        let before = try checkpoint()
        let list = TodoList(name: name)
        list.iconName = iconName
        context.insert(list)
        try save(before: before, action: "新建清单")
        return list
    }

    func renameList(_ list: TodoList, name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw StoreError.emptyListName }
        let before = try checkpoint()
        list.name = name
        try save(before: before, action: "重命名清单")
    }

    func changeIcon(_ list: TodoList, iconName: String) throws {
        let before = try checkpoint()
        list.iconName = iconName
        try save(before: before, action: "更换清单图标")
    }

    func deleteList(_ list: TodoList) async throws {
        let before = try checkpoint()
        let ids = try todos(in: list).map(\.id)
        context.delete(list)
        try save(before: before, action: "删除清单")
        ids.forEach { notifications?.cancel(id: $0) }
    }

    @discardableResult
    func createTodo(in list: TodoList, title: String) throws -> TodoItem {
        try insertTodo(in: list, title: title, notes: "", reminderAt: nil)
    }

    @discardableResult
    func createTodo(in list: TodoList, title: String, notes: String, reminderAt: Date?) async throws -> TodoItem {
        let todo = try insertTodo(in: list, title: title, notes: notes, reminderAt: reminderAt)
        await notifications?.sync(todo)
        return todo
    }

    private func insertTodo(in list: TodoList, title: String, notes: String, reminderAt: Date?) throws -> TodoItem {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw StoreError.emptyTitle }
        let before = try checkpoint()
        let todo = TodoItem(title: title, list: list)
        todo.notes = notes
        todo.reminderAt = reminderAt
        todo.manualPosition = (try todos(in: list).compactMap(\.manualPosition).min() ?? 0) - 1
        context.insert(todo)
        try save(before: before, action: "新建待办")
        TaskSound.play("Pop")
        return todo
    }

    private func save(before: TodoSnapshot?, action: String) throws {
        do { try context.save() }
        catch { context.rollback(); throw error }
        if let before { registerUndo(before, action: action) }
    }

    private func checkpoint() throws -> TodoSnapshot? {
        guard undoManager != nil else { return nil }
        return try TodoSnapshot(context: context)
    }

    private func registerUndo(_ snapshot: TodoSnapshot, action: String) {
        undoManager?.registerUndo(withTarget: context) { [self] _ in
            do {
                let inverse = try TodoSnapshot(context: context)
                try snapshot.restore(in: context)
                registerUndo(inverse, action: action)
                // Invalidate in-flight scheduling before rebuilding restored reminders.
                for id in Set((inverse.items + snapshot.items).map(\.id)) { notifications?.cancel(id: id) }
                Task {
                    do { await notifications?.reconcile(try allTodos()) }
                    catch { onUndoError?(error) }
                }
            } catch { onUndoError?(error) }
        }
        undoManager?.setActionName(action)
    }

    func updateTodo(_ todo: TodoItem, title: String, notes: String, reminderAt: Date?) async throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw StoreError.emptyTitle }
        let before = try checkpoint()
        todo.title = title
        todo.notes = notes
        todo.reminderAt = reminderAt
        try save(before: before, action: "编辑待办")
        await notifications?.sync(todo)
    }

    func setCompleted(_ todo: TodoItem, completed: Bool) async throws {
        let before = try checkpoint()
        let wasCompleted = todo.completedAt != nil
        todo.completedAt = completed ? .now : nil
        try save(before: before, action: completed ? "完成待办" : "恢复待办")
        if completed && !wasCompleted { TaskSound.play("Glass") }
        await notifications?.sync(todo)
    }

    func moveTodo(_ todo: TodoItem, to list: TodoList) throws {
        guard todo.list?.id != list.id else { return }
        let before = try checkpoint()
        todo.manualPosition = (try todos(in: list).compactMap(\.manualPosition).min() ?? 0) - 1
        todo.list = list
        try save(before: before, action: "移动待办")
    }

    func setManualOrder(_ list: TodoList, enabled: Bool) throws {
        guard (list.manualOrderEnabled == true) != enabled else { return }
        let items = TodoOrdering.sorted(try todos(in: list), manual: true)
        let before = try checkpoint()
        // Normalize all ranks, including completed tasks, without losing a saved manual order.
        for (index, item) in items.enumerated() { item.manualPosition = index }
        list.manualOrderEnabled = enabled
        try save(before: before, action: "更改排序方式")
    }

    func reorderTodo(_ todo: TodoItem, relativeTo target: TodoItem, after: Bool) throws {
        guard let list = todo.list,
              target.list?.id == list.id, todo.id != target.id,
              todo.completedAt == nil, target.completedAt == nil else { return }
        var items = TodoOrdering.sorted(try todos(in: list), manual: list.manualOrderEnabled == true)
        items.removeAll { $0.id == todo.id }
        guard let targetIndex = items.firstIndex(where: { $0.id == target.id }) else { return }
        let before = try checkpoint()
        list.manualOrderEnabled = true
        items.insert(todo, at: targetIndex + (after ? 1 : 0))
        for (index, item) in items.enumerated() { item.manualPosition = index }
        try save(before: before, action: "调整待办顺序")
    }

    func setReminder(_ todo: TodoItem, date: Date?) async throws {
        guard todo.reminderAt != date else { return }
        let before = try checkpoint()
        todo.reminderAt = date
        try save(before: before, action: date == nil ? "清除提醒" : "更改提醒时间")
        await notifications?.sync(todo)
    }

    func deleteTodo(_ todo: TodoItem) async throws {
        let before = try checkpoint()
        let id = todo.id
        context.delete(todo)
        try save(before: before, action: "删除待办")
        notifications?.cancel(id: id)
    }
}

enum TodoReminderDate {
    static func date(dayOffset: Int, existing: Date?, now: Date = .now, calendar: Calendar = .current) -> Date {
        let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) ?? now
        let time = existing.map { calendar.dateComponents([.hour, .minute], from: $0) }
        // Calendar resolves daylight-saving gaps to the next valid local time.
        return calendar.date(bySettingHour: time?.hour ?? 9, minute: time?.minute ?? 0, second: 0, of: day) ?? day
    }
}
