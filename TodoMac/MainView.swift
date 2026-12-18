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
    @State private var quickDrafts: [UUID: String] = [:]
    @State private var completionNotice: UUID?
    @FocusState private var editorTitleFocused: Bool
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var captureListID: UUID?
    @FocusState private var searchFocused: Bool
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
    private var selectionTitle: String {
        if selectedListID == TodoFilter.today { return "今天" }
        if selectedListID == TodoFilter.overdue { return "已逾期" }
        return selectedList?.name ?? "今天"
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
        detail
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name.NSUndoManagerCheckpoint)) { _ in
            canUndoTask = undoManager?.canUndo ?? false
            if undoManager?.undoActionName != "完成待办" { completionNotice = nil }
        }
        .task(id: completionNotice) {
            guard let notice = completionNotice else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled && completionNotice == notice { completionNotice = nil }
        }
        .onChange(of: searchText) { _, text in
            dragState.reset()
            if !text.isEmpty { showCompleted = true }
        }
        .onChange(of: selectedListID) { _, _ in
            dragState.reset()
            completionNotice = nil
            captureListID = nil
            showCompleted = false
        }
        .onChange(of: openTodos.map(\.id)) { _, _ in dragState.reset() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { filterDate = $0 }
        .tint(TodoStyle.accent)
        .frame(minWidth: 580, minHeight: 470)
        .focusedSceneValue(\.todoWindowCommands, windowActions)
        .toolbar(removing: .title)
        .toolbarBackground(TodoStyle.toolbar, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                viewSelector
            }
            ToolbarSpacer(.flexible, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openSearch()
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("搜索全部清单（⌘F）")
                .accessibilityLabel("搜索全部清单")
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .primaryAction) {
                moreMenu
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .onChange(of: lists.map(\.id), initial: true) { _, ids in
            if !isSmartList && !ids.contains(where: { $0.uuidString == selectedListID }) {
                selectedListID = TodoFilter.today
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
                if selectedListID.isEmpty { selectedListID = TodoFilter.today }
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private var windowActions: TodoWindowActions {
        guard !showEditor && !showNewList && renamingList == nil else {
            return TodoWindowActions()
        }
        var actions = TodoWindowActions(newList: addList, search: openSearch)
        if !lists.isEmpty { actions.newTask = { openTodoEditor(nil) } }
        return actions
    }

    private var viewSelector: some View {
        Menu {
            viewChoice("今天", icon: "calendar", id: TodoFilter.today)
            viewChoice("已逾期", icon: "clock.badge.exclamationmark", id: TodoFilter.overdue)
            if !lists.isEmpty {
                Divider()
                ForEach(lists) { list in
                    viewChoice(list.name, icon: list.displayedIcon, id: list.id.uuidString)
                }
            }
            Divider()
            Button("新建清单…", systemImage: "plus", action: addList)
        } label: {
            Text(selectionTitle)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
        }
        .help("切换视图或清单")
        .accessibilityLabel("切换视图或清单：\(selectionTitle)")
    }

    private func viewChoice(_ title: String, icon: String, id: String) -> some View {
        Button {
            closeSearch()
            selectedListID = id
        } label: {
            Label(title, systemImage: selectedListID == id ? "checkmark" : icon)
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("新建待办…", systemImage: "plus") { openTodoEditor(nil) }
                .disabled(lists.isEmpty)
            Button("撤销任务操作", systemImage: "arrow.uturn.backward", action: undoLatestTaskAction)
                .disabled(!canUndoTask)
            if let list = selectedList {
                Divider()
                Menu("待办排序", systemImage: "arrow.up.arrow.down") {
                    Button { setSort(list, manual: false) } label: {
                        Label("创建时间（最新在前）", systemImage: canReorder ? "clock" : "checkmark")
                    }
                    Button { setSort(list, manual: true) } label: {
                        Label("手动排序", systemImage: canReorder ? "checkmark" : "arrow.up.arrow.down")
                    }
                }
                Button("重命名清单…") { editList(list, iconOnly: false) }
                Button("更换清单图标…") { editList(list, iconOnly: true) }
                Button("删除清单…", role: .destructive) { deletingList = list }
            }
            Divider()
            SettingsLink { Label("设置…", systemImage: "gearshape") }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        .help("更多操作")
        .accessibilityLabel("更多操作")
    }

    private func addList() {
        listName = ""
        listIcon = "list.bullet"
        iconOnly = false
        showNewList = true
    }

    private func editList(_ list: TodoList, iconOnly: Bool) {
        self.iconOnly = iconOnly
        listName = list.name
        listIcon = list.displayedIcon
        renamingList = list
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if showSearch { searchBox.padding(.bottom, 16) }
                Text(dateCaption)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TodoStyle.secondary)
                    .padding(.bottom, 8)
                Text(displayTitle)
                    .font(.system(size: 36, weight: .semibold))
                    .tracking(-0.8)
                    .foregroundStyle(TodoStyle.ink)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 16)

                capture.padding(.bottom, 5)

                if completionNotice != nil && undoManager?.undoActionName == "完成待办" && canUndoTask {
                    HStack(spacing: 8) {
                        Label("待办已完成", systemImage: "checkmark")
                            .font(.callout)
                            .foregroundStyle(TodoStyle.secondary)
                        Button("撤销", action: undoLatestTaskAction)
                            .buttonStyle(.borderless)
                            .font(.callout)
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, 8)
                }

                if notifications.permissionDenied {
                    HStack(spacing: 8) {
                        Label("通知未开启，待办会保存但不会弹出提醒", systemImage: "bell.slash")
                        Spacer(minLength: 8)
                        Button("打开系统设置") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    .font(.caption)
                    .foregroundStyle(TodoStyle.secondary)
                    .padding(.vertical, 8)
                }
                if let message = notifications.failureMessage {
                    Text(message).font(.caption).foregroundStyle(.red).padding(.vertical, 8)
                }

                if todos.isEmpty {
                    emptyState
                } else {
                    ForEach(openTodos) { todo in
                        VStack(spacing: 0) {
                            todoRow(todo)
                            Rectangle()
                                .fill(TodoStyle.hairline)
                                .frame(height: 1)
                                .padding(.leading, 35)
                                .accessibilityHidden(true)
                        }
                        .transition(rowTransition)
                    }
                    if !completedTodos.isEmpty {
                        DisclosureGroup(isExpanded: $showCompleted) {
                            ForEach(completedTodos) { todo in todoRow(todo).transition(rowTransition) }
                        } label: {
                            Text("已完成 · \(completedTodos.count)")
                                .font(.system(size: 13))
                                .foregroundStyle(TodoStyle.secondary)
                        }
                        .tint(TodoStyle.secondary)
                        .padding(.top, 25)
                    }
                }
            }
            .padding(.vertical, 43)
            .padding(.horizontal, 28)
            .frame(maxWidth: 696)
            .frame(maxWidth: .infinity, alignment: .top)
            .animation(motion, value: openTodos.map(\.id))
            .animation(motion, value: completedTodos.map(\.id))
            .animation(motion, value: showCompleted)
            .animation(motion, value: dragState.target)
            .animation(motion, value: dragState.after)
        }
        .scrollIndicators(.automatic)
        .background(TodoStyle.canvas(colorScheme))
    }

    private var dateCaption: String {
        let parts = Calendar.current.dateComponents([.month, .day], from: filterDate)
        let week = filterDate.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "zh-Hans")))
        return "\(parts.month ?? 1) 月 \(parts.day ?? 1) 日 · \(week)"
    }

    private var searchBox: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("搜索全部清单的标题与备注", text: $searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onExitCommand(perform: closeSearch)
            Button(action: closeSearch) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭搜索")
        }
        .font(.system(size: 14))
        .foregroundStyle(TodoStyle.ink)
        .padding(.horizontal, 11)
        .frame(height: 38)
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(TodoStyle.hairline) }
        .onAppear { searchFocused = true }
    }

    private func openSearch() {
        showSearch = true
        searchFocused = true
    }

    private func closeSearch() {
        searchText = ""
        showSearch = false
        searchFocused = false
    }

    @ViewBuilder private var capture: some View {
        if let list = selectedList, !showSearch, captureListID == list.id {
            HStack(spacing: 0) {
                TodoComposer(text: draftBinding(for: list.id), onSubmit: { quickAdd(in: list) })
                Button {
                    captureListID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .help("收起快速输入")
                .accessibilityLabel("收起快速输入")
            }
            .id(list.id)
            .onExitCommand { captureListID = nil }
        } else if !showSearch {
            Button {
                if let list = selectedList { captureListID = list.id }
                else { openTodoEditor(nil) }
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: "plus").font(.system(size: 16, weight: .regular))
                    Text("添加待办").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("⌘N")
                        .font(.system(size: 11))
                        .foregroundStyle(TodoStyle.secondary)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(TodoStyle.ink)
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(lists.isEmpty)
            .help("添加待办；⌘N 打开完整编辑器")
        }
    }

    private func draftBinding(for listID: UUID) -> Binding<String> {
        Binding(get: { quickDrafts[listID, default: ""] }, set: { quickDrafts[listID] = $0 })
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
            let completed = todo.completedAt == nil
            completionNotice = nil
            Task {
                await perform {
                    try await store.setCompleted(todo, completed: completed)
                    if completed {
                        completionNotice = UUID()
                        canUndoTask = undoManager?.canUndo ?? false
                        AccessibilityNotification.Announcement("待办已完成").post()
                    }
                }
            }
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
                    .buttonStyle(.bordered)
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
                .buttonStyle(.borderedProminent)
                .disabled(listName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 370)
        .tint(TodoStyle.accent)
        .background(TodoStyle.canvas(colorScheme))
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
                VStack(alignment: .leading, spacing: 5) {
                    Picker("清单", selection: $newTaskListID) {
                        ForEach(lists) { Text($0.name).tag(Optional($0.id)) }
                    }
                    if isSmartList {
                        Text("不设提醒的待办不会出现在此视图。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                TextField("待办标题", text: $title)
                    .focused($editorTitleFocused)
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
                    .buttonStyle(.bordered)
                    .disabled(isSaving)
                    .keyboardShortcut(.cancelAction)
                Button("保存") { saveTodo() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 420)
        .tint(TodoStyle.accent)
        .background(TodoStyle.canvas(colorScheme))
        .defaultFocus($editorTitleFocused, true)
        .interactiveDismissDisabled(isSaving)
    }

    private func quickAdd(in list: TodoList) {
        guard list.id == selectedList?.id else { return }
        let title = quickDrafts[list.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        do {
            try store.createTodo(in: list, title: title)
            quickDrafts[list.id] = ""
        } catch { errorMessage = error.localizedDescription }
    }

    private func undoLatestTaskAction() {
        completionNotice = nil
        NSApp.keyWindow?.makeFirstResponder(nil)
        undoManager?.undo()
        canUndoTask = undoManager?.canUndo ?? false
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
