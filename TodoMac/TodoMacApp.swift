import AppKit
import SwiftUI
import SwiftData

@main
struct TodoMacApp: App {
    @AppStorage("appTheme") private var theme = AppTheme.system.rawValue
    private let storage: Result<ModelContainer, Error> = Result {
        let directory = URL.applicationSupportDirectory.appendingPathComponent("com.guodong.TodoMac", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = ModelConfiguration(url: directory.appendingPathComponent("TodoMac.store"), cloudKitDatabase: .none)
        return try ModelContainer(for: TodoList.self, TodoItem.self, configurations: configuration)
    }

    var body: some Scene {
        Window("待办", id: "main") {
            Group {
                switch storage {
                case .success(let container):
                    MainView().modelContainer(container)
                case .failure(let error):
                    ContentUnavailableView {
                        Label("无法打开本地数据", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(error.localizedDescription).textSelection(.enabled)
                    }
                    .frame(minWidth: 450, minHeight: 300)
                }
            }
            .onChange(of: theme, initial: true) { _, value in
                NSApp.appearance = (AppTheme(rawValue: value) ?? .system).appearance
            }
        }
        .defaultSize(width: 1040, height: 660)
        .commands { TodoWindowCommands() }

        Settings { AppSettingsView() }
    }
}


struct TodoWindowActions {
    var newTask: (() -> Void)?
    var newList: (() -> Void)?
    var search: (() -> Void)?
}

extension FocusedValues {
    @Entry var todoWindowCommands: TodoWindowActions?
}

struct TodoWindowCommands: Commands {
    @FocusedValue(\.todoWindowCommands) private var actions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建待办…") { actions?.newTask?() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(actions?.newTask == nil)
            Button("新建清单…") { actions?.newList?() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions?.newList == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("搜索待办…") { actions?.search?() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(actions?.search == nil)
        }
    }
}
