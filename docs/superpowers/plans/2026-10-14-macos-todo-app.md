# macOS Todo App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Build a local macOS todo app with lists, timed notifications, and a compact window that switches between always-on-top and desktop modes.

**Architecture:** A single SwiftUI app target owns one SwiftData container shared by the main window and an AppKit-managed compact window. A notification coordinator maps each todo's stable ID to one pending UserNotifications request and reconciles requests at launch.

**Tech Stack:** Swift 6, SwiftUI, AppKit, SwiftData, UserNotifications, Xcode 27; no third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-10-13-macos-todo-app-design.md`

## Execution status (2026-10-15)

Implementation is present on `codex/macos-todo-app`. All 15 temporary automated tests passed, live system notification delivery after process exit passed, and the test files/target were removed before the final Release build. Main/compact data sync and desktop-panel survival/reopen were verified in the UI. Remaining unchecked steps refer to advanced Spaces/full-screen/Stage Manager/multi-display and visual appearance checks; see `TodoMac/README.md`.

## Global Constraints

- Deployment target: macOS 26.0 or newer; macOS only.
- Local SwiftData storage; no CloudKit, account, or network access.
- Use system glass material and native controls; do not copy Apple's branded assets.
- Keep scope to the features in the spec; no repeating tasks, subtasks, tags, or sync.
- Temporary unit tests must be removed before delivery, after their results are recorded.
- Keep unrelated `.idea/` files untouched.

## Review Focus

- A title containing only whitespace must not create or save a todo (Task 1 test).
- Deleting a list must delete its todos and pending notifications, without leaving orphans (Task 2 test).
- An overdue or completed todo must never schedule a new notification (Task 2 test).
- Denied notification permission must not discard the todo or its reminder time (Task 2 test).
- Reopening a compact window after a display change must keep it on a visible screen (Task 4 manual check).

---

## File map

- `TodoMac/TodoMac.xcodeproj/project.pbxproj`: macOS app target, deployment target, bundle settings, assets and source membership.
- `TodoMac/TodoMac/TodoMacApp.swift`: app entry, shared model container, main window commands and startup reconciliation.
- `TodoMac/TodoMac/Models.swift`: SwiftData list/todo models and title validation.
- `TodoMac/TodoMac/TodoStore.swift`: list/todo mutations and transactional save behavior.
- `TodoMac/TodoMac/NotificationCoordinator.swift`: permission, request scheduling, cancellation and launch reconciliation.
- `TodoMac/TodoMac/MainView.swift`: two-column SwiftUI layout and list/todo editing.
- `TodoMac/TodoMac/CompactView.swift`: small-window content shared by both modes.
- `TodoMac/TodoMac/CompactWindowController.swift`: AppKit window creation, levels, visibility, position and mode persistence.
- `TodoMac/TodoMac/Assets.xcassets`: app icon and accent color, both original and simple.
- `TodoMac/README.md`: supported macOS version, build/run steps, feature scope and local-data location.
- `TodoMac/TodoMacTests/`: temporary tests during implementation only; remove before handoff.

### Task 1: Native app, models, and local persistence

**Files:** Create `TodoMac/TodoMac.xcodeproj/project.pbxproj`, `TodoMac/TodoMac/TodoMacApp.swift`, `TodoMac/TodoMac/Models.swift`, `TodoMac/TodoMac/TodoStore.swift`, `TodoMac/TodoMac/Assets.xcassets`; temporary test `TodoMac/TodoMacTests/ModelTests.swift`.

**Interfaces:** `TodoList` has `id: UUID`, `name: String`, `createdAt: Date`, and cascading `todos: [TodoItem]`. `TodoItem` has `id: UUID`, `title: String`, `notes: String`, `reminderAt: Date?`, `completedAt: Date?`, and `list: TodoList?`. `TodoStore` exposes `createList(name:)`, `renameList(_:name:)`, `deleteList(_:)`, `createTodo(in:title:)`, `updateTodo(_:title:notes:reminderAt:)`, `setCompleted(_:completed:)`, `deleteTodo(_:)`, all saving through one `ModelContext` and returning/throwing errors rather than silently losing edits.

- [x] Create the Xcode app and test targets with `MACOSX_DEPLOYMENT_TARGET = 26.0`, a shared SwiftData container and original minimal assets; confirm the empty app builds.
- [x] Write temporary tests: first launch creates one default list; trimmed whitespace-only titles are rejected; list deletion cascades to todos; a saved todo reloads with its reminder and completion state.
- [x] Run `xcodebuild test -project TodoMac/TodoMac.xcodeproj -scheme TodoMac -destination 'platform=macOS'`; confirm the tests fail for the missing model/store behavior.
- [x] Implement the models and store without CloudKit integration.
- [x] Run the same test command; expect all Task 1 tests to pass. Launch once and confirm the default list appears after restart.
- [x] Commit the production files and temporary tests as `feat: add local todo model`.

### Task 2: Notification lifecycle

**Files:** Create `TodoMac/TodoMac/NotificationCoordinator.swift`; modify `TodoMac/TodoMac/TodoStore.swift` and `TodoMac/TodoMac/TodoMacApp.swift`; temporary test `TodoMac/TodoMacTests/NotificationTests.swift`.

**Interfaces:** `NotificationCoordinator` exposes `sync(_ todo: TodoItem) async`, `cancel(id: UUID)`, and `reconcile(_ todos: [TodoItem]) async`; notification identifiers equal `todo.id.uuidString`. `TodoStore` invokes sync/cancel after successful data saves and makes notification status available for the UI. Inject a small notification client protocol only if needed to test UserNotifications calls without changing the public behavior.

- [x] Write temporary tests for future incomplete reminders, completed/overdue reminders, edit replacement, delete/list-delete cancellation, denied permission preserving data, and launch reconciliation removing orphan requests.
- [x] Run the targeted notification tests and confirm they fail for missing behavior.
- [x] Implement permission request on first future reminder, one-shot calendar notification requests, cancellation and reconciliation. Surface denied or failed scheduling without rolling back saved todo data.
- [x] Run all macOS tests; expect the notification tests and Task 1 tests to pass. Verify a short future reminder manually with the app closed.
- [x] Commit as `feat: schedule local todo reminders`.

### Task 3: Main window and glass interface

**Files:** Create `TodoMac/TodoMac/MainView.swift`; modify `TodoMac/TodoMac/TodoMacApp.swift`, `TodoMac/TodoMac/Assets.xcassets`.

**Interfaces:** `MainView` receives the shared `TodoStore` and selected list state. It calls only store mutations for list/todo changes and displays the coordinator's permission/error state.

- [x] Write a short manual acceptance checklist covering list create/rename/delete confirmation, todo create/edit/delete, complete/restore, sort order, overdue label, keyboard focus and notification-denied messaging.
- [x] Build the dual-column native UI, edit sheet/inspector and system glass treatment. Keep todo body text opaque enough to read; use native button labels and accessibility identifiers where needed.
- [ ] Run `xcodebuild build -project TodoMac/TodoMac.xcodeproj -scheme TodoMac -destination 'platform=macOS'`; expect success. Execute the checklist in light/dark and reduced-transparency modes.
- [x] Commit as `feat: add native todo interface`.

### Task 4: Compact window modes and delivery

**Files:** Create `TodoMac/TodoMac/CompactView.swift`, `TodoMac/TodoMac/CompactWindowController.swift`, `TodoMac/README.md`; modify `TodoMac/TodoMac/TodoMacApp.swift`; remove temporary `TodoMac/TodoMacTests/` after verification.

**Interfaces:** `CompactWindowController` exposes `show(mode: CompactMode)`, `close()`, and `setMode(_:)`; `CompactMode` is `.alwaysOnTop` or `.desktop`. Both modes host one `CompactView` backed by the same `TodoStore` and selected-list state as the main window. Persist mode and window frame with `UserDefaults`; clamp restored frame to an available screen.

- [x] Build a manual checklist for mode switching, single-instance behavior, drag/reopen, quick add, completion sync, opening the main window, multiple Spaces, full screen, Stage Manager, Finder icons and display changes.
- [x] Implement the one-window controller and compact SwiftUI content. Use the floating window level for always-on-top and an appropriate desktop-level AppKit window for desktop mode; do not show it over full-screen apps.
- [ ] Run the full `xcodebuild test` and `xcodebuild build` commands, then execute the manual checklist on macOS 26 hardware. Record any OS-level desktop-mode limitation in the README rather than claiming unverified behavior.
- [x] Remove temporary unit tests, rerun the build, confirm `git diff --check`, and document the test results and build steps in `TodoMac/README.md`.
- [x] Commit as `feat: add compact desktop todo window`.
