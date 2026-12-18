import AppKit
import SwiftUI

@MainActor @Observable
final class TodoDragState {
    var source: UUID?
    var target: UUID?
    var after = false
    @ObservationIgnored private var rows: [UUID: WeakRow] = [:]

    private struct WeakRow { weak var view: TodoDragTarget.TargetView? }

    func register(_ view: TodoDragTarget.TargetView) { rows[view.id] = WeakRow(view: view) }
    func unregister(_ view: TodoDragTarget.TargetView) {
        if rows[view.id]?.view === view { rows[view.id] = nil }
    }
    func row(_ id: UUID?) -> TodoDragTarget.TargetView? { id.flatMap { rows[$0]?.view } }

    func begin(_ id: UUID) { source = id; target = nil; after = false }
    func hover(_ id: UUID, after: Bool) {
        guard source != nil, source != id else { target = nil; return }
        target = id
        self.after = after
    }
    func reset() { source = nil; target = nil; after = false }

    func update(at screenPoint: NSPoint, in window: NSWindow) {
        guard source != nil else { return }
        let point = window.convertPoint(fromScreen: screenPoint)
        let candidates = rows.values.compactMap(\.view).filter { $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
        if let view = candidates.first(where: { $0.bounds.contains($0.convert(point, from: nil)) }) {
            let local = view.convert(point, from: nil)
            hover(view.id, after: local.y > view.bounds.midY)
        } else if let current = row(target), current.window === window,
                  current.bounds.insetBy(dx: 0, dy: -12).contains(current.convert(point, from: nil)) {
            // Keep the insertion gap stable while the pointer is inside that gap.
        } else { target = nil }
    }

    func commit() -> Bool {
        guard let source, let target, source != target, let row = row(target) else { return false }
        return row.commit?(source, target, after) ?? false
    }
}

struct TodoDragTarget: NSViewRepresentable {
    let id: UUID
    let state: TodoDragState
    let commit: (UUID, UUID, Bool) -> Bool

    func makeNSView(context: Context) -> TargetView { TargetView() }
    func updateNSView(_ view: TargetView, context: Context) {
        view.state?.unregister(view)
        view.id = id
        view.state = state
        view.commit = commit
        state.register(view)
    }
    static func dismantleNSView(_ view: TargetView, coordinator: ()) { view.state?.unregister(view) }

    final class TargetView: NSView {
        var id = UUID()
        weak var state: TodoDragState?
        var commit: ((UUID, UUID, Bool) -> Bool)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

// This is an internal list reorder, not a pasteboard drag. A fixed-size panel
// avoids the system thumbnail/formation animation and cross-framework drop routing.
struct TodoDragHandle: NSViewRepresentable {
    let id: UUID
    let title: String
    let state: TodoDragState
    let preview: () -> NSImage?

    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {
        view.id = id
        view.state = state
        view.preview = preview
        view.toolTip = "拖动调整顺序；按 Esc 取消"
        view.setAccessibilityLabel("拖动调整\(title)的顺序")
    }

    final class HandleView: NSView {
        var id = UUID()
        var state: TodoDragState?
        var preview: (() -> NSImage?)?
        private var downEvent: NSEvent?
        private(set) var previewPanel: NSPanel?
        private var scrollTimer: Timer?
        private var monitor: Any?
        private var deactivateObserver: NSObjectProtocol?
        private var closeObserver: NSObjectProtocol?
        private weak var dragScrollView: NSScrollView?
        private weak var dragWindow: NSWindow?
        override var acceptsFirstResponder: Bool { false }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) { downEvent = event }
        override func mouseUp(with event: NSEvent) { downEvent = nil }

        override func mouseDragged(with event: NSEvent) {
            guard let downEvent, previewPanel == nil,
                  hypot(event.locationInWindow.x - downEvent.locationInWindow.x,
                        event.locationInWindow.y - downEvent.locationInWindow.y) >= 4,
                  let window else { return }
            startDrag(at: window.convertPoint(toScreen: event.locationInWindow))
        }

        func startDrag(at screenPoint: NSPoint) {
            guard previewPanel == nil, state?.source == nil, let window,
                  let image = preview?(), image.size.width > 0, image.size.height > 0 else { return }
            downEvent = nil
            dragWindow = window
            dragScrollView = enclosingScrollView
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: image.size),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.animationBehavior = .none
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = true
            panel.level = .floating
            panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
            let imageView = NSImageView(frame: NSRect(origin: .zero, size: image.size))
            imageView.image = image
            imageView.imageScaling = .scaleNone
            panel.contentView = imageView
            previewPanel = panel
            state?.begin(id)
            updateDrag(at: screenPoint)
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
            // The monitor retains the source until mouse-up even when LazyVStack
            // recycles its row during autoscroll. finishDrag removes the monitor.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) { [self] event in
                if event.type == .keyDown {
                    if event.keyCode == 53 { finishDrag(cancelled: true); return nil }
                    return event
                }
                let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                updateDrag(at: point)
                if event.type == .leftMouseUp { finishDrag(cancelled: false) }
                return nil
            }
            deactivateObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.finishDrag(cancelled: true) }
            }
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.finishDrag(cancelled: true) }
            }
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrollAtEdge() }
            }
            RunLoop.main.add(timer, forMode: .common)
            scrollTimer = timer
        }

        func updateDrag(at screenPoint: NSPoint) {
            guard let panel = previewPanel, let window = dragWindow else { return }
            guard state?.source == id else { finishDrag(cancelled: true); return }
            // Only move the origin. Never resize or scale the row preview.
            panel.setFrameOrigin(NSPoint(x: screenPoint.x - 20, y: screenPoint.y - panel.frame.height / 2 + 3))
            let point = window.convertPoint(fromScreen: screenPoint)
            if let scroll = dragScrollView,
               !scroll.bounds.contains(scroll.convert(point, from: nil)) { state?.target = nil; return }
            state?.update(at: screenPoint, in: window)
        }

        @discardableResult func finishDrag(cancelled: Bool) -> Bool {
            guard let panel = previewPanel else { return false }
            let returnRow = state?.row(id)
            let accepted = !cancelled && (state?.commit() ?? false)
            state?.reset()
            previewPanel = nil
            downEvent = nil
            scrollTimer?.invalidate(); scrollTimer = nil
            if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
            if let deactivateObserver { NotificationCenter.default.removeObserver(deactivateObserver) }; deactivateObserver = nil
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }; closeObserver = nil
            dragScrollView = nil
            dragWindow = nil
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
                if !accepted, let returnRow, let window = returnRow.window, !returnRow.visibleRect.isEmpty {
                    let rect = window.convertToScreen(returnRow.convert(returnRow.bounds, to: nil))
                    panel.animator().setFrameOrigin(NSPoint(x: rect.minX, y: rect.midY - panel.frame.height / 2))
                }
                panel.animator().alphaValue = 0
            } completionHandler: {
                Task { @MainActor in
                    panel.parent?.removeChildWindow(panel)
                    panel.close()
                }
            }
            return accepted
        }

        private func scrollAtEdge() {
            guard previewPanel != nil else { return }
            guard state?.source == id, let scroll = dragScrollView, let window = dragWindow,
                  let document = scroll.documentView else { finishDrag(cancelled: true); return }
            let screenPoint = NSEvent.mouseLocation
            let point = scroll.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            guard scroll.bounds.contains(point) else { state?.target = nil; return }
            let topDistance = scroll.isFlipped ? point.y - scroll.bounds.minY : scroll.bounds.maxY - point.y
            let bottomDistance = scroll.bounds.height - topDistance
            let edge: CGFloat = 40
            let velocity: CGFloat
            if topDistance < edge { velocity = -8 * (1 - topDistance / edge) }
            else if bottomDistance < edge { velocity = 8 * (1 - bottomDistance / edge) }
            else { return }
            let clip = scroll.contentView
            var origin = clip.bounds.origin
            origin.y += document.isFlipped ? velocity : -velocity
            origin.y = min(max(origin.y, document.bounds.minY), max(document.bounds.minY, document.bounds.maxY - clip.bounds.height))
            clip.scroll(to: origin)
            scroll.reflectScrolledClipView(clip)
            updateDrag(at: screenPoint)
        }
    }
}

struct TodoDragPreview: View {
    let title: String
    let notes: String
    let reminderAt: Date?
    let width: CGFloat
    let scheme: ColorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "circle").font(.system(size: 19, weight: .light)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14)).lineLimit(3)
                if !notes.isEmpty { Text(notes).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let reminderAt { TodoReminderBadge(date: reminderAt, completed: false) }
        }
        .padding(14)
        .frame(width: max(240, width - 12), alignment: .leading)
        .background(TodoStyle.canvas(scheme).opacity(0.50), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.10)))
        .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.16), radius: 5, y: 3)
        .padding(6)
        .environment(\.colorScheme, scheme)
    }
}

struct TodoDragDestination<Content: View>: View {
    let id: UUID
    let state: TodoDragState
    let content: Content
    let commit: (UUID, UUID, Bool) -> Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isTarget: Bool { state.target == id }

    var body: some View {
        VStack(spacing: 0) {
            if isTarget && !state.after { insertionLine }
            content
                .opacity(state.source == id ? 0.30 : 1)
                .background(TodoDragTarget(id: id, state: state, commit: commit))
            if isTarget && state.after { insertionLine }
        }
        .contentShape(Rectangle())

        .animation(TodoStyle.motion(reduceMotion: reduceMotion), value: state.target)
        .animation(TodoStyle.motion(reduceMotion: reduceMotion), value: state.after)
        .animation(TodoStyle.motion(reduceMotion: reduceMotion), value: state.source)
    }

    private var insertionLine: some View {
        Capsule().fill(TodoStyle.accent).frame(height: 2)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .accessibilityHidden(true)
    }
}
