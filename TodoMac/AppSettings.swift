import AppKit
import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "瓷白"
        case .dark: "炭黑"
        }
    }
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

struct AppSettingsView: View {
    @AppStorage("appTheme") private var theme = AppTheme.system.rawValue
    @AppStorage("taskSoundsEnabled") private var soundsEnabled = false

    var body: some View {
        Form {
            Section {
                Picker("外观", selection: $theme) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.title).tag(theme.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Label("外观", systemImage: "circle.lefthalf.filled")
            } footer: {
                Text("选择喜欢的外观，或随 macOS 自动切换。")
            }
            Section {
                Toggle("任务音效", isOn: $soundsEnabled)
                    .toggleStyle(.switch)
            } header: {
                Label("声音", systemImage: "speaker.wave.2")
            } footer: {
                Text("创建和完成任务时播放轻提示音。")
            }
        }
        .formStyle(.grouped)
        .padding(16)
        .frame(width: 440, height: 310)
        .tint(TodoStyle.accent)
        .onChange(of: theme, initial: true) { _, value in
            NSApp.appearance = (AppTheme(rawValue: value) ?? .system).appearance
        }
    }
}

@MainActor
enum TaskSound {
    static func play(_ name: NSSound.Name) {
        guard UserDefaults.standard.bool(forKey: "taskSoundsEnabled") else { return }
        NSSound(named: name)?.play()
    }
}
