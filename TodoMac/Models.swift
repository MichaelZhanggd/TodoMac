import Foundation
import SwiftData

@Model
final class TodoList {
    var id: UUID
    var name: String
    var manualOrderEnabled: Bool? = nil
    var iconName: String? = nil
    var displayedIcon: String { iconName ?? (name == "工作" ? "briefcase" : name == "生活" ? "house" : "list.bullet") }
    var createdAt: Date
    @Relationship(deleteRule: .cascade, inverse: \TodoItem.list)
    var todos: [TodoItem]

    init(name: String) {
        id = UUID()
        self.name = name
        createdAt = .now
        todos = []
    }
}

@Model
final class TodoItem {
    var id: UUID
    var title: String
    var notes: String
    var reminderAt: Date?
    var completedAt: Date?
    var createdAt: Date? = nil
    var manualPosition: Int? = nil
    var list: TodoList?

    init(title: String, list: TodoList?) {
        id = UUID()
        self.title = title
        notes = ""
        reminderAt = nil
        completedAt = nil
        createdAt = .now
        self.list = list
    }
}

// Older tasks have no creation timestamp; keep their previous relative order.
@MainActor
enum TodoOrdering {
    static func sorted(_ items: [TodoItem], manual: Bool) -> [TodoItem] {
        items.sorted { a, b in
            if manual, a.manualPosition != b.manualPosition {
                return (a.manualPosition ?? Int.max) < (b.manualPosition ?? Int.max)
            }
            if a.createdAt != b.createdAt {
                return (a.createdAt ?? .distantPast) > (b.createdAt ?? .distantPast)
            }
            if a.createdAt == nil, a.reminderAt != b.reminderAt {
                return (a.reminderAt ?? .distantFuture) < (b.reminderAt ?? .distantFuture)
            }
            return a.title == b.title ? a.id.uuidString < b.id.uuidString : a.title < b.title
        }
    }
}
