import SwiftUI
import AppKit
import QuickLookUI

// Window-local shortcuts leave normal typing, sheets and other windows alone.
struct ReviewKeyboard: NSViewRepresentable {
    var handle: (NSEvent) -> Bool
    func makeNSView(context: Context) -> NSView { context.coordinator.view }
    func updateNSView(_ nsView: NSView, context: Context) { context.coordinator.handle = handle }
    func makeCoordinator() -> Coordinator { Coordinator(handle: handle) }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.stop() }
    final class Coordinator {
        let view = NSView()
        var handle: (NSEvent) -> Bool
        var monitor: Any?
        init(handle: @escaping (NSEvent) -> Bool) {
            self.handle = handle
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.view.window, event.window === window,
                      window.isKeyWindow, window.attachedSheet == nil,
                      !(window.firstResponder is NSTextView), !(window.firstResponder is NSTextField) else { return event }
                return self.handle(event) ? nil : event
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

struct MediaQuickLook: NSViewRepresentable {
    let url: URL
    let sources: [SourceFolder]
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> QLPreviewView {
        context.coordinator.access = sources.map(\.url).filter { $0.startAccessingSecurityScopedResource() }
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ nsView: QLPreviewView, context: Context) { nsView.previewItem = url as NSURL }
    static func dismantleNSView(_ nsView: QLPreviewView, coordinator: Coordinator) {
        nsView.close()
        coordinator.access.forEach { $0.stopAccessingSecurityScopedResource() }
        coordinator.access = []
    }
    final class Coordinator { var access: [URL] = [] }
}
