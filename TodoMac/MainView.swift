import AppKit
import SwiftData
import SwiftUI

struct MainView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.undoManager) private var undoManager
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \TodoList.createdAt) private var lists: [TodoList]
    @Query private var allTodos: [TodoItem]
    @AppStorage("selectedListID") private var selectedListID = ""
    @State private var notifications = NotificationCoordinator.shared
    @State private var showNewList = false
    @State private var listName = ""
    @State private var listIcon = "list.bullet"
    @State private var iconOnly = false
    @State private var renamingList: TodoList?
    @State private var deletingList: TodoList?
    @State private var showEditor = false
    @State private var editingTodo: TodoItem?
    @State private var title = ""
    @State private var notes = ""
    @State private var hasReminder = false
    @State private var reminderAt = Date().addingTimeInterval(3600)
    @State private var showCompleted = false
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var quickTitle = ""
    @State private var searchText = ""
    @State private var filterDate = Date()
    @State private var newTaskListID: UUID?
    @State private var canUndoTask = false
    @State private var dragState = TodoDragState()

    private var motion: Animation? { TodoStyle.motion(reduceMotion: reduceMotion) }
    private var rowTransition: AnyTransition { reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)) }

    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isSmartList: Bool { [TodoFilter.today, TodoFilter.overdue].contains(selectedListID) }
    private var displayTitle: String { isSearching ? "搜索结果" : selectedListID == TodoFilter.today ? "今天" : selectedListID == TodoFilter.overdue ? "已逾期" : selectedList?.name ?? "待办" }

    private var store: TodoStore { TodoStore(context: modelContext, notifications: notifications, undoManager: undoManager, onUndoError: { errorMessage = $0.localizedDescription }) }
    private var selectedList: TodoList? { lists.first { $0.id.uuidString == selectedListID } }
    private var selection: Binding<String?> {
        Binding(get: { selectedListID }, set: { selectedListID = $0 ?? ""; searchText = "" })
    }
    private var allowsReordering: Bool { selectedList != nil && !isSearching && !isSmartList }
    private var canReorder: Bool { allowsReordering && selectedList?.manualOrderEnabled == true }
    private var openTodos: [TodoItem] {
        TodoOrdering.sorted(todos.filter { $0.completedAt == nil }, manual: canReorder)
    }
    private var completedTodos: [TodoItem] {
        TodoOrdering.sorted(todos.filter { $0.completedAt != nil }, manual: false)
    }
    private var todos: [TodoItem] { TodoFilter.items(allTodos, selection: selectedListID, query: searchText, now: filterDate) }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name.NSUndoManagerCheckpoint)) { _ in canUndoTask = undoManager?.canUndo ?? false }
        .searchable(text: $searchText, prompt: "搜索全部清单的标题与备注")
        .onChange(of: searchText) { _, text in
            dragState.reset()
            if !text.isEmpty { showCompleted = true }
        }
        .onChange(of: selectedListID) { _, _ in dragState.reset() }
        .onChange(of: openTodos.map(\.id)) { _, _ in dragState.reset() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { filterDate = $0 }
        .tint(TodoStyle.accent)
        .frame(minWidth: 760, minHeight: 520)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("撤销任务操作", systemImage: "arrow.uturn.backward") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    undoManager?.undo()
                    canUndoTask = undoManager?.canUndo ?? false
                }
                .disabled(!canUndoTask)
                .help("撤销最近一次任务或清单操作（⌘Z）")
                Button("新建待办", systemImage: "plus") { openTodoEditor(nil) }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(lists.isEmpty)
                    .help("新建待办（⌘N）")
            }
        }
        .onChange(of: lists.map(\.id), initial: true) { _, ids in
            if !isSmartList && !ids.contains(where: { $0.uuidString == selectedListID }) {
                selectedListID = ids.first?.uuidString ?? ""
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                filterDate = .now
                Task {
                    do { await notifications.reconcile(try store.allTodos()) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
        }
        .sheet(isPresented: $showNewList) { listEditor(isRename: false) }
        .sheet(item: $renamingList) { _ in listEditor(isRename: true) }
        .sheet(isPresented: $showEditor) { todoEditor }
        .confirmationDialog("删除“\(deletingList?.name ?? "")”及其中所有待办？", isPresented: Binding(get: { deletingList != nil }, set: { if !$0 { deletingList = nil } })) {
            Button("删除清单", role: .destructive) {
                guard let list = deletingList else { return }
                Task { await perform { try await store.deleteList(list) } }
                deletingList = nil
            }
        }
        .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task {
            do {
                try TodoStore(context: modelContext).ensureDefaultList()
                undoManager?.levelsOfUndo = 50
                await notifications.reconcile(try store.allTodos())
                if selectedListID.isEmpty { selectedListID = lists.first?.id.uuidString ?? "" }
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private var sidebar: some View {
        List(selection: selection) {
            Section {
                smartRow("今天", icon: "calendar", id: TodoFilter.today)
                smartRow("已逾期", icon: "clock.badge.exclamationmark", id: TodoFilter.overdue)
            }
            Section {
                ForEach(lists) { list in
                    HStack(spacing: 11) {
                        Image(systemName: list.displayedIcon)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(TodoStyle.accent)
                            .frame(width: 28, height: 28)
                            .background(TodoStyle.accent.opacity(0.10), in: .rect(cornerRadius: 8))
                        Text(list.name)
                            .font(.system(size: 14, weight: list.id == selectedList?.id ? .medium : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(allTodos.filter { $0.list?.id == list.id && $0.completedAt == nil }.count)")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .tag(list.id.uuidString)
                    .contextMenu {
                        Button("重命名") { iconOnly = false; listName = list.name; listIcon = list.displayedIcon; renamingList = list }
                        Button("更换图标…") { iconOnly = true; listName = list.name; listIcon = list.displayedIcon; renamingList = list }
                        Button("删除清单", role: .destructive) { deletingList = list }
                    }
                }
            } header: {
                Text("我的清单")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 16)
                    .padding(.bottom, 5)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("待办")
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 270)
        .safeAreaInset(edge: .bottom) {
            Button {
                listName = ""
                listIcon = "list.bullet"
                iconOnly = false
                showNewList = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 25, height: 25)
                        .background(.primary.opacity(0.06), in: .circle)
                    Text("添加清单").font(.system(size: 13))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(16)
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if notifications.permissionDenied {
                HStack(spacing: 10) {
                    Image(systemName: "bell.slash").foregroundStyle(TodoStyle.accent)
                    Text("通知未开启，待办会保存但不会弹出提醒")
                    Spacer(minLength: 8)
                    Button("打开系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderless)
                }
                .font(.system(size: 12))
                .padding(12)
                .background(TodoStyle.accent.opacity(0.06), in: .rect(cornerRadius: 10))
                .padding(.horizontal, 32)
                .padding(.top, 12)
            }
            if let message = notifications.failureMessage {
                Text(message).font(.caption).foregroundStyle(.red).padding(12)
            }
            if selectedList != nil || isSmartList || isSearching {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(displayTitle)
                            .font(.system(size: 28, weight: .semibold))
                            .tracking(-0.4)
                            .contentTransition(.opacity)
                            .animation(motion, value: displayTitle)
                            .lineLimit(2)
                        HStack {
                            Text("\(openTodos.count) 项待办")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            if let list = selectedList, !isSearching {
                                Menu {
                                    Button { setSort(list, manual: false) } label: {
                                        Label("创建时间（最新在前）", systemImage: list.manualOrderEnabled == true ? "clock" : "checkmark")
                                    }
                                    Button { setSort(list, manual: true) } label: {
                                        Label("手动排序", systemImage: list.manualOrderEnabled == true ? "checkmark" : "arrow.up.arrow.down")
                                    }
                                } label: {
                                    Text(canReorder ? "手动排序" : "最新在前").font(.system(size: 12))
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .help("选择待办排序方式；手动模式可拖拽调整")
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 24)
                    .padding(.bottom, 22)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if todos.isEmpty {
                                emptyState
                            } else {
                                if openTodos.isEmpty {
                                    Text("待办已全部完成")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                        .padding(20)
                                }
                                ForEach(openTodos) { todo in
                                    VStack(spacing: 0) {
                                        todoRow(todo)
                                        Divider().opacity(0.18).padding(.leading, 46)
                                    }
                                    .transition(rowTransition)
                                }
                                if !completedTodos.isEmpty {
                                    DisclosureGroup(isExpanded: $showCompleted) {
                                        ForEach(completedTodos) { todo in todoRow(todo).transition(rowTransition) }
                                    } label: {
                                        Text("已完成 \(completedTodos.count)")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    .tint(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 22)
                                }
                            }
                        }
                        .padding(.bottom, 20)
                        .animation(motion, value: openTodos.map(\.id))
                        .animation(motion, value: completedTodos.map(\.id))
                        .animation(motion, value: showCompleted)
                        .animation(motion, value: dragState.target)
                        .animation(motion, value: dragState.after)
                        // Selection changes should not animate old rows into a different list.
                        .id(selectedListID)
                    }
                    .scrollIndicators(.automatic)

                    if !isSmartList && !isSearching {
                        TodoComposer(text: $quickTitle, onSubmit: quickAdd)
                            .padding(.horizontal, 10)
                            .padding(.top, 12)
                            .padding(.bottom, 16)
                    } else {
                        Button { openTodoEditor(nil) } label: {
                            Label("添加待办…", systemImage: "plus")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(.primary.opacity(0.035), in: .rect(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .disabled(lists.isEmpty)
                        .padding(.horizontal, 10)
                        .padding(.top, 12)
                        .padding(.bottom, 16)
                    }
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ContentUnavailableView("选择或添加一个清单", systemImage: "list.bullet")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TodoStyle.canvas(colorScheme))
        .navigationTitle(displayTitle)
    }

    @ViewBuilder private var emptyState: some View {
        if isSearching {
            ContentUnavailableView {
                Label("没有找到匹配的待办", systemImage: "magnifyingglass")
            } description: {
                Text("试试其他关键词，或清空搜索查看清单。")
            } actions: {
                Button("清空搜索") { searchText = "" }
            }
            .frame(maxWidth: .infinity, minHeight: 220)
        } else if isSmartList {
            ContentUnavailableView {
                Label(selectedListID == TodoFilter.today ? "今天没有到期的待办" : "没有逾期任务",
                      systemImage: selectedListID == TodoFilter.today ? "calendar" : "checkmark.circle")
            } description: {
                Text(selectedListID == TodoFilter.today ? "设置今天的提醒时间，待办就会出现在这里。" : "有提醒时间已过的未完成任务时，会显示在这里。")
            }
            .frame(maxWidth: .infinity, minHeight: 220)
        } else {
            TodoEmptyState()
        }
    }

    @ViewBuilder private func todoRow(_ todo: TodoItem) -> some View {
        let row = TodoTaskRow(todo: todo, lists: lists, showSource: isSearching || isSmartList, onToggle: {
            Task { await perform { try await store.setCompleted(todo, completed: todo.completedAt == nil) } }
        }, onOpen: { openTodoEditor(todo) }, onMove: { list in
            do { try store.moveTodo(todo, to: list) }
            catch { errorMessage = error.localizedDescription }
        }, onDelete: {
            Task { await perform { try await store.deleteTodo(todo) } }
        }, onReminder: { date in
            try await store.setReminder(todo, date: date)
            filterDate = .now
        }, onMoveUp: reorderAction(todo, offset: -1), onMoveDown: reorderAction(todo, offset: 1), canDrag: allowsReordering && todo.completedAt == nil, dragState: dragState)
        if allowsReordering && todo.completedAt == nil {
            TodoDragDestination(id: todo.id, state: dragState, content: row) { sourceID, targetID, after in
                guard allowsReordering,
                      let source = openTodos.first(where: { $0.id == sourceID }),
                      let target = openTodos.first(where: { $0.id == targetID }) else { return false }
                do {
                    try store.reorderTodo(source, relativeTo: target, after: after)
                    return true
                } catch { errorMessage = error.localizedDescription; return false }
            }
        } else { row }
    }

    private func setSort(_ list: TodoList, manual: Bool) {
        do { try store.setManualOrder(list, enabled: manual) }
        catch { errorMessage = error.localizedDescription }
    }

    private func reorderAction(_ todo: TodoItem, offset: Int) -> (() -> Void)? {
        guard allowsReordering, let index = openTodos.firstIndex(where: { $0.id == todo.id }),
              openTodos.indices.contains(index + offset) else { return nil }
        let target = openTodos[index + offset]
        return {
            do { try store.reorderTodo(todo, relativeTo: target, after: offset > 0) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func listEditor(isRename: Bool) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Image(systemName: listIcon)
                    .font(.system(size: 20))
                    .foregroundStyle(TodoStyle.accent)
                    .frame(width: 42, height: 42)
                    .background(TodoStyle.accent.opacity(0.10), in: .rect(cornerRadius: 12))
                Text(isRename ? (iconOnly ? "更换图标" : "重命名清单") : "新建清单")
                    .font(.system(size: 22, weight: .semibold))
            }
            if !iconOnly {
            TextField("清单名称", text: $listName)
                .font(.system(size: 16))
                .textFieldStyle(.plain)
                .padding(14)
                .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
            }
            if !isRename || iconOnly { ListIconPicker(selection: $listIcon) }
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { if isRename { renamingList = nil } else { showNewList = false } }
                    .buttonStyle(.glass)
                    .tint(.gray)
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    do {
                        if isRename, let list = renamingList {
                            if iconOnly { try store.changeIcon(list, iconName: listIcon) }
                            else { try store.renameList(list, name: listName) }
                        }
                        else { let list = try store.createList(name: listName, iconName: listIcon); selectedListID = list.id.uuidString }
                        renamingList = nil
                        showNewList = false
                    } catch { errorMessage = error.localizedDescription }
                }
                .buttonStyle(.glassProminent)
                .disabled(listName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 370)
        .tint(TodoStyle.accent)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private var todoEditor: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(TodoStyle.accent)
                    .frame(width: 42, height: 42)
                    .background(TodoStyle.accent.opacity(0.10), in: .rect(cornerRadius: 12))
                Text(editingTodo == nil ? "新建待办" : "编辑待办")
                    .font(.system(size: 22, weight: .semibold))
            }
            if editingTodo == nil {
                Picker("清单", selection: $newTaskListID) {
                    ForEach(lists) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                TextField("待办标题", text: $title)
                    .font(.system(size: 17, weight: .medium))
                    .textFieldStyle(.plain)
                    .padding(14)
                    .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
                TextEditor(text: $notes)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .frame(height: 82)
                    .padding(8)
                    .background(.quaternary.opacity(0.22), in: .rect(cornerRadius: 12))
                    .overlay(alignment: .topLeading) {
                        if notes.isEmpty {
                            Text("添加备注（可选）")
                                .font(.system(size: 13))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 15)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("备注")
            }
            VStack(spacing: 14) {
                Toggle(isOn: $hasReminder) {
                    Label("到期提醒", systemImage: "bell")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                if hasReminder {
                    Divider().opacity(0.4)
                    DatePicker("日期与时间", selection: $reminderAt, displayedComponents: [.date, .hourAndMinute])
                        .font(.system(size: 12))
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.22), in: .rect(cornerRadius: 12))
            .animation(motion, value: hasReminder)
            HStack(spacing: 10) {
                if editingTodo != nil {
                    Button("删除", role: .destructive) {
                        guard let todo = editingTodo else { return }
                        Task {
                            await perform {
                                try await store.deleteTodo(todo)
                                showEditor = false
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(isSaving)
                }
                Spacer()
                Button("取消") { showEditor = false }
                    .buttonStyle(.glass)
                    .tint(.gray)
                    .disabled(isSaving)
                    .keyboardShortcut(.cancelAction)
                Button("保存") { saveTodo() }
                    .buttonStyle(.glassProminent)
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 420)
        .tint(TodoStyle.accent)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .interactiveDismissDisabled(isSaving)
    }

    private func smartRow(_ title: String, icon: String, id: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(id == TodoFilter.overdue ? Color.orange : TodoStyle.accent)
                .frame(width: 28, height: 28)
                .background((id == TodoFilter.overdue ? Color.orange : TodoStyle.accent).opacity(0.10), in: .rect(cornerRadius: 8))
            Text(title).font(.system(size: 14, weight: selectedListID == id ? .medium : .regular))
            Spacer()
            Text("\(TodoFilter.items(allTodos, selection: id, query: "", now: filterDate).count)")
                .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.vertical, 4)
        .tag(id)
    }

    private func quickAdd() {
        guard let list = selectedList else { return }
        do {
            try store.createTodo(in: list, title: quickTitle)
            quickTitle = ""
        } catch { errorMessage = error.localizedDescription }
    }

    private func openTodoEditor(_ todo: TodoItem?) {
        newTaskListID = todo?.list?.id ?? selectedList?.id ?? lists.first?.id
        editingTodo = todo
        title = todo?.title ?? ""
        notes = todo?.notes ?? ""
        hasReminder = todo?.reminderAt != nil
        reminderAt = todo?.reminderAt ?? Date().addingTimeInterval(3600)
        showEditor = true
    }

    private func saveTodo() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                if let todo = editingTodo {
                    try await store.updateTodo(todo, title: title, notes: notes, reminderAt: hasReminder ? reminderAt : nil)
                } else {
                    guard let list = lists.first(where: { $0.id == newTaskListID }) else { return }
                    try await store.createTodo(in: list, title: title, notes: notes, reminderAt: hasReminder ? reminderAt : nil)
                }
                showEditor = false
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func perform(_ operation: () async throws -> Void) async {
        do { try await operation() }
        catch { errorMessage = error.localizedDescription }
    }
}
