import AppKit
import SwiftUI

@MainActor
final class RejoinAppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    private weak var mainWindow: NSWindow?
    private var openWindow: OpenWindowAction?
    private var periodicSync: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        periodicSync = Task { [store] in
            await store.mobileSharing.startPeriodicSync(store: store)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        periodicSync?.cancel()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard sender.activationPolicy() == .accessory else { return true }
        showMainWindow()
        return false
    }

    func trackMainWindow(_ window: NSWindow, openWindow: OpenWindowAction) {
        self.openWindow = openWindow
        guard mainWindow !== window else { return }
        if let mainWindow {
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: mainWindow)
        }
        mainWindow = window
        NotificationCenter.default.addObserver(self, selector: #selector(mainWindowWillClose(_:)),
                                               name: NSWindow.willCloseNotification, object: window)
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        openWindow?(id: "main")
        NSApp.activate()
    }

    @objc private func mainWindowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

struct MainWindowTracker: NSViewRepresentable {
    let appDelegate: RejoinAppDelegate
    @Environment(\.openWindow) private var openWindow

    func makeNSView(context: Context) -> Tracker { Tracker() }

    func updateNSView(_ view: Tracker, context: Context) {
        let openWindow = openWindow
        view.onMoveToWindow = { [weak appDelegate] window in
            appDelegate?.trackMainWindow(window, openWindow: openWindow)
        }
        view.reportWindow()
    }

    final class Tracker: NSView {
        var onMoveToWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportWindow()
        }

        func reportWindow() {
            if let window { onMoveToWindow?(window) }
        }
    }
}
