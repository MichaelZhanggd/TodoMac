import Foundation

enum TodoFilter {
    static let today = "today"
    static let overdue = "overdue"

    static func items(_ todos: [TodoItem], selection: String, query: String, now: Date, calendar: Calendar = .current) -> [TodoItem] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return todos.filter { todo in
            if !query.isEmpty {
                return todo.title.localizedStandardContains(query) || todo.notes.localizedStandardContains(query)
            }
            switch selection {
            case today:
                return todo.completedAt == nil && todo.reminderAt.map { calendar.isDate($0, inSameDayAs: now) } == true
            case overdue:
                return todo.completedAt == nil && todo.reminderAt.map { $0 < now } == true
            default:
                return todo.list?.id.uuidString == selection
            }
        }
    }
}
