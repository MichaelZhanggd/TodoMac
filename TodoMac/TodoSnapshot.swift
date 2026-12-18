import Foundation
import SwiftData

// Value snapshots survive SwiftData cascade deletion and retain notification IDs.
@MainActor
struct TodoSnapshot {
    struct ListState {
        let id: UUID
        let name: String
        let iconName: String?
        let manualOrderEnabled: Bool?
        let createdAt: Date
    }
    struct ItemState {
        let id: UUID
        let listID: UUID?
        let title: String
        let notes: String
        let reminderAt: Date?
        let completedAt: Date?
        let createdAt: Date?
        let manualPosition: Int?
    }
    let lists: [ListState]
    let items: [ItemState]

    init(context: ModelContext) throws {
        lists = try context.fetch(FetchDescriptor<TodoList>()).map {
            ListState(id: $0.id, name: $0.name, iconName: $0.iconName, manualOrderEnabled: $0.manualOrderEnabled, createdAt: $0.createdAt)
        }
        items = try context.fetch(FetchDescriptor<TodoItem>()).map {
            ItemState(id: $0.id, listID: $0.list?.id, title: $0.title, notes: $0.notes, reminderAt: $0.reminderAt, completedAt: $0.completedAt, createdAt: $0.createdAt, manualPosition: $0.manualPosition)
        }
    }

    func restore(in context: ModelContext) throws {
        do {
            let existingLists = try context.fetch(FetchDescriptor<TodoList>())
            let existingItems = try context.fetch(FetchDescriptor<TodoItem>())
            var byListID = Dictionary(uniqueKeysWithValues: existingLists.map { ($0.id, $0) })
            let byItemID = Dictionary(uniqueKeysWithValues: existingItems.map { ($0.id, $0) })
            let itemIDs = Set(items.map(\.id))
            let listIDs = Set(lists.map(\.id))
            for item in existingItems where !itemIDs.contains(item.id) { context.delete(item) }
            for state in lists {
                let list: TodoList
                if let existing = byListID[state.id] { list = existing }
                else {
                    list = TodoList(name: state.name)
                    list.id = state.id
                    context.insert(list)
                    byListID[state.id] = list
                }
                list.name = state.name
                list.iconName = state.iconName
                list.manualOrderEnabled = state.manualOrderEnabled
                list.createdAt = state.createdAt
            }
            for state in items {
                let item: TodoItem
                if let existing = byItemID[state.id] { item = existing }
                else {
                    item = TodoItem(title: state.title, list: state.listID.flatMap { byListID[$0] })
                    item.id = state.id
                    context.insert(item)
                }
                item.title = state.title
                item.notes = state.notes
                item.reminderAt = state.reminderAt
                item.completedAt = state.completedAt
                item.createdAt = state.createdAt
                item.manualPosition = state.manualPosition
                item.list = state.listID.flatMap { byListID[$0] }
            }
            for list in existingLists where !listIDs.contains(list.id) { context.delete(list) }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
