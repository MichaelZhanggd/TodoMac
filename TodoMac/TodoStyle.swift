import AppKit
import SwiftUI

enum TodoStyle {
    static let accent = adaptive(light: (0.25, 0.34, 0.47), dark: (0.66, 0.75, 0.88))
    static let overdue = adaptive(light: (0.65, 0.24, 0.19), dark: (1.00, 0.58, 0.52))

    private static func adaptive(
        light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }

    static func motion(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .smooth(duration: 0.22, extraBounce: 0)
    }

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.125, green: 0.122, blue: 0.118)
            : Color(red: 0.977, green: 0.967, blue: 0.947)
    }

    static func composerSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.172, green: 0.168, blue: 0.160)
            : Color(red: 0.997, green: 0.992, blue: 0.979)
    }

    static func reminderText(_ date: Date, relativeTo now: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour().minute())
        if calendar.isDate(date, inSameDayAs: now) {
            return date < now ? "已逾期 · \(time)" : "今天 \(time)"
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let dayStyle = sameYear ? Date.FormatStyle.dateTime.month().day() : Date.FormatStyle.dateTime.year().month().day()
        if date < now { return "已逾期 · \(date.formatted(dayStyle))" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
        if days == 1 { return "明天 \(time)" }
        let style = sameYear ? Date.FormatStyle.dateTime.month().day().hour().minute() : Date.FormatStyle.dateTime.year().month().day().hour().minute()
        return date.formatted(style)
    }
}

struct TodoReminderBadge: View {
    let date: Date
    let completed: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let overdue = !completed && date < timeline.date
            let color: Color = completed ? .secondary : overdue ? TodoStyle.overdue : .secondary
            Text(completed ? date.formatted(date: .abbreviated, time: .shortened) : TodoStyle.reminderText(date, relativeTo: timeline.date))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(color)
                .fixedSize()
                .help(date.formatted(date: .complete, time: .shortened))
                .accessibilityLabel("提醒时间：\(date.formatted(date: .complete, time: .shortened))")
        }
    }
}

struct TodoTaskRow: View {
    let todo: TodoItem
    let lists: [TodoList]
    let showSource: Bool
    let onToggle: () -> Void
    let onOpen: () -> Void
    let onMove: (TodoList) -> Void
    let onDelete: () -> Void
    let onReminder: (Date?) async throws -> Void
    var onMoveUp: (() -> Void)? = nil
    var onMoveDown: (() -> Void)? = nil
    var canDrag = false
    var dragState: TodoDragState? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var rowWidth: CGFloat = 500
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var showReminder = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if canDrag, let dragState {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 28)
                    .overlay {
                        TodoDragHandle(id: todo.id, title: todo.title, state: dragState) {
                            let renderer = ImageRenderer(content: TodoDragPreview(title: todo.title, notes: todo.notes,
                                reminderAt: todo.reminderAt, width: rowWidth, scheme: colorScheme))
                            renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
                            return renderer.nsImage
                        }
                    }
                    .accessibilityLabel("拖动调整\(todo.title)的顺序")
            }
            Button(action: onToggle) {
                Image(systemName: todo.completedAt == nil ? "circle" : "checkmark.circle.fill")
                    .font(.system(size: 19, weight: .light))
                    .contentTransition(.symbolEffect(.replace, options: .nonRepeating))
                    .foregroundStyle(todo.completedAt == nil ? Color.secondary.opacity(0.8) : TodoStyle.accent)
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tint(TodoStyle.accent)
            .accessibilityLabel(todo.completedAt == nil ? "完成\(todo.title)" : "恢复\(todo.title)")

            Button(action: onOpen) { taskText }
                .buttonStyle(.plain)
                .accessibilityLabel("编辑\(todo.title)")
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

            Button { showReminder = true } label: {
                Group {
                    if let date = todo.reminderAt {
                        TodoReminderBadge(date: date, completed: todo.completedAt != nil)
                    } else {
                        Image(systemName: "calendar.badge.plus")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 24)
                    }
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("更改提醒日期与时间")
            .accessibilityLabel("更改\(todo.title)的提醒时间")
            .popover(isPresented: $showReminder, arrowEdge: .bottom) {
                TodoReminderPicker(date: todo.reminderAt, completed: todo.completedAt != nil, onSave: onReminder)
            }

            Menu { taskActions } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
            .accessibilityLabel("\(todo.title)的更多操作")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
        .background(hovered ? TodoStyle.accent.opacity(0.045) : .clear, in: .rect(cornerRadius: 8))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
        .contextMenu { taskActions }
        .onHover { hovered = $0 }
        .animation(TodoStyle.motion(reduceMotion: reduceMotion), value: hovered)
        .animation(TodoStyle.motion(reduceMotion: reduceMotion), value: todo.completedAt)
        .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
    }

    @ViewBuilder private var taskActions: some View {
        Button("编辑详情…", action: onOpen)
        Button("更改提醒时间…") { showReminder = true }
        Menu("移到清单") {
            ForEach(lists) { list in
                Button { onMove(list) } label: {
                    Label(list.name, systemImage: list.id == todo.list?.id ? "checkmark" : list.displayedIcon)
                }
                .disabled(list.id == todo.list?.id)
            }
        }
        if onMoveUp != nil || onMoveDown != nil {
            Divider()
            Button("上移") { onMoveUp?() }.disabled(onMoveUp == nil)
            Button("下移") { onMoveDown?() }.disabled(onMoveDown == nil)
        }
        Divider()
        Button("删除待办", role: .destructive, action: onDelete)
    }

    private var taskText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(todo.title)
                .font(.system(size: 14))
                .foregroundStyle(todo.completedAt == nil ? .primary : .secondary)
                .strikethrough(todo.completedAt != nil)
                .help(todo.title)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if !todo.notes.isEmpty {
                Text(todo.notes)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if showSource, let list = todo.list {
                Label(list.name, systemImage: list.displayedIcon)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.top, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct TodoReminderPicker: View {
    let originalDate: Date?
    let completed: Bool
    let onSave: (Date?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(date: Date?, completed: Bool, onSave: @escaping (Date?) async throws -> Void) {
        originalDate = date
        self.completed = completed
        self.onSave = onSave
        _date = State(initialValue: date ?? Date().addingTimeInterval(3600))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("提醒时间", systemImage: "calendar")
                .font(.system(size: 14, weight: .semibold))
            HStack {
                Button("今天") { chooseDay(0) }
                Button("明天") { chooseDay(1) }
                Spacer()
            }
            DatePicker("日期与时间", selection: $date, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.field)
                .labelsHidden()
                .accessibilityLabel("日期与时间")
            Text(originalDate == nil ? "快捷日期默认 09:00，可自由调整。" : "快捷日期保留原提醒的时分，可自由调整。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if completed {
                Text("任务已完成，恢复后才会安排未来提醒。")
                    .font(.caption).foregroundStyle(.secondary)
            } else if date <= .now {
                Label("时间已过，将标记为逾期，不补发通知。", systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            Divider()
            HStack {
                if originalDate != nil {
                    Button("清除提醒") { save(nil) }
                        .buttonStyle(.borderless)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save(date) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
        .tint(TodoStyle.accent)
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
    }

    private func chooseDay(_ offset: Int) {
        date = TodoReminderDate.date(dayOffset: offset, existing: originalDate)
    }

    private func save(_ value: Date?) {
        guard !isSaving else { return }
        isSaving = true
        Task {
            do { try await onSave(value); dismiss() }
            catch { errorMessage = error.localizedDescription }
            isSaving = false
        }
    }
}

struct TodoComposer: View {
    @Binding var text: String
    let onSubmit: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onSubmit) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isEmpty ? Color.secondary : TodoStyle.accent)
                    .frame(width: 29, height: 29)
                    .background(TodoStyle.accent.opacity(0.08), in: .rect(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .disabled(isEmpty)
            .accessibilityLabel("添加待办")
            TextField("添加待办…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focused)
                .onSubmit { if !isEmpty { onSubmit() } }
            Image(systemName: "return")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(TodoStyle.composerSurface(colorScheme), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(focused ? TodoStyle.accent.opacity(0.65) : Color.primary.opacity(0.09), lineWidth: focused ? 1.5 : 1)
        }
        .animation(TodoStyle.motion(reduceMotion: reduceMotion), value: focused)
    }
}

struct TodoEmptyState: View {

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checklist")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(TodoStyle.accent)
                .frame(width: 72, height: 72)
                .background(TodoStyle.accent.opacity(0.07), in: .rect(cornerRadius: 20))
                .accessibilityHidden(true)
            Text("从一件小事开始")
                .font(.system(size: 16, weight: .medium))
            Text("在上方输入待办，按回车添加。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 240)
    }
}

struct ListIconPicker: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: String
    private let icons: [(symbol: String, title: String)] = [
        ("list.bullet", "清单"), ("briefcase", "工作"), ("house", "生活"),
        ("cart", "购物"), ("book", "阅读"), ("airplane", "旅行"),
        ("figure.run", "运动"), ("gift", "礼物"), ("heart", "健康"),
        ("star", "收藏"), ("lightbulb", "灵感"), ("graduationcap", "学习"),
        ("cup.and.saucer", "休闲"), ("music.note", "音乐"), ("leaf", "自然"),
        ("gamecontroller", "游戏"), ("fork.knife", "美食"), ("calendar", "计划")
    ]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 10) {
            ForEach(icons, id: \.symbol) { icon in
                Button { selection = icon.symbol } label: {
                    Image(systemName: icon.symbol)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(selection == icon.symbol ? TodoStyle.canvas(colorScheme) : TodoStyle.accent)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(selection == icon.symbol ? TodoStyle.accent : TodoStyle.accent.opacity(0.08), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .help(icon.title)
                .accessibilityLabel(icon.title)
                .accessibilityAddTraits(selection == icon.symbol ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("清单图标")
    }
}
