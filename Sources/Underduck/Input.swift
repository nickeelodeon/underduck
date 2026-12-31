import AppKit
import MixerCore
import SwiftUI

extension VolumeScroll {
    /// How much a scroll should change the volume, or nil to ignore it.
    static func change(_ e: NSEvent) -> Double? {
        guard e.momentumPhase.isEmpty else { return nil }   // gliding on after letting go would overshoot
        return change(x: e.scrollingDeltaX, y: e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas, natural: e.isDirectionInvertedFromDevice)
    }
}

/// Reports scrolling over the view it sits behind, without getting in the way of clicks and drags.
struct ScrollCatcher: NSViewRepresentable {
    let action: (Double) -> Void
    final class Catcher: NSView {
        var action: ((Double) -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            monitor.map(NSEvent.removeMonitor); monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                MainActor.assumeIsolated { self?.take(e) ?? false } ? nil : e
            }
        }
        private func take(_ e: NSEvent) -> Bool {
            guard let window, e.window === window, !isHiddenOrHasHiddenAncestor, bounds.contains(convert(e.locationInWindow, from: nil)) else { return false }
            if let change = VolumeScroll.change(e), change != 0 { action?(change) }
            return true
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { monitor.map(NSEvent.removeMonitor) }
    }
    func makeNSView(context: Context) -> Catcher { let v = Catcher(); v.action = action; return v }
    func updateNSView(_ v: Catcher, context: Context) { v.action = action }
}

/// Tells whether the panel is being used from the keyboard, so the focus outline only shows when it helps.
struct KeyboardWatcher: NSViewRepresentable {
    @Binding var active: Bool
    final class Watcher: NSView {
        var changed: ((Bool) -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            monitor.map(NSEvent.removeMonitor); monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] e in
                MainActor.assumeIsolated { if let self, let w = self.window, e.window === w { self.changed?(e.type == .keyDown) } }
                return e
            }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { monitor.map(NSEvent.removeMonitor) }
    }
    func makeNSView(context: Context) -> Watcher { let v = Watcher(); v.changed = { if active != $0 { active = $0 } }; return v }
    func updateNSView(_ v: Watcher, context: Context) {}
}
private struct KeyboardInUse: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var keyboardInUse: Bool { get { self[KeyboardInUse.self] } set { self[KeyboardInUse.self] = newValue } }
}
