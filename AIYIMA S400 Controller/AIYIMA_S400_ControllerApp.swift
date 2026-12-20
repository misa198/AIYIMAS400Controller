import SwiftUI
import AppKit

final class ControllerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ControllerAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let controller = SpeakerController()
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var menuPanel: ControllerPanel?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "showTrayIcon") == nil {
            defaults.set(defaults.string(forKey: "presentationMode") == "menuBar", forKey: "showTrayIcon")
        }
        NSApp.setActivationPolicy(.regular)
        installMenus()
        showWindow()
        setTrayVisible(defaults.bool(forKey: "showTrayIcon"))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        statusItem == nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        if statusItem != nil {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        closePanel()
        showWindow()
        return true
    }

    private func setTrayVisible(_ visible: Bool) {
        if visible {
            installStatusItem()
        } else {
            closePanel()
            menuPanel?.contentViewController = nil
            menuPanel = nil
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
        }
    }

    private func showWindow() {
        NSApp.setActivationPolicy(.regular)
        let window: NSWindow
        if let mainWindow {
            window = mainWindow
        } else {
            let hosting = NSHostingController(rootView: ContentView(
                model: controller,
                onTrayVisibilityChanged: { [weak self] in self?.setTrayVisible($0) }
            ))
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 690),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "AIYIMA S400 Controller"
            window.delegate = self
            window.contentViewController = hosting
            window.contentMinSize = NSSize(width: 820, height: 650)
            window.setContentSize(NSSize(width: 900, height: 690))
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("AIYIMAControllerWindow")
            mainWindow = window
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "hifispeaker.fill", accessibilityDescription: "AIYIMA S400")
            button.image?.isTemplate = true
            button.toolTip = "AIYIMA S400 Controller · Right-click for window and Quit"
            button.target = self
            button.action = #selector(togglePanel)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        let panel = ControllerPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.animationBehavior = .none
        panel.contentViewController = NSHostingController(rootView: TrayPanelView(model: controller)
            .frame(width: 340, height: 200))
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 14
        panel.contentView?.layer?.masksToBounds = true
        statusItem = item
        menuPanel = panel
    }

    @objc private func togglePanel() {
        guard let button = statusItem?.button, let panel = menuPanel else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            closePanel()
            let menu = NSMenu()
            let openItem = menu.addItem(withTitle: "Open window", action: #selector(openMainWindow), keyEquivalent: "")
            openItem.target = self
            menu.addItem(.separator())
            let quitItem = menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            quitItem.target = NSApp
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
            return
        }
        if panel.isVisible {
            closePanel()
        } else {
            showPanel(panel, from: button)
        }
    }

    @objc private func openMainWindow() {
        closePanel()
        showWindow()
    }

    private func showPanel(_ panel: ControllerPanel, from button: NSStatusBarButton) {
        guard let window = button.window,
              let screen = window.screen ?? NSScreen.main else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        var frame = panel.frame
        frame.origin.x = max(visible.minX + 8, min(anchor.midX - frame.width / 2, visible.maxX - frame.width - 8))
        frame.origin.y = min(anchor.minY, visible.maxY) - frame.height - 6

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let initialFrame = reduceMotion ? frame : frame.offsetBy(dx: 0, dy: 7)
        panel.setFrame(initialFrame, display: true)
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        monitorOutsideClicks()

        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(frame, display: true)
            }
        }
    }

    private func isInsideStatusItem(_ point: NSPoint) -> Bool {
        guard let button = statusItem?.button, let window = button.window else { return false }
        let bounds = window.convertToScreen(button.convert(button.bounds, to: nil))
        return bounds.contains(point)
    }

    private func monitorOutsideClicks() {
        stopClickMonitors()
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            guard let self, let panel = self.menuPanel, panel.isVisible else { return event }
            if event.window !== panel,
               event.window !== self.statusItem?.button?.window,
               !self.isInsideStatusItem(NSEvent.mouseLocation) {
                self.closePanel()
            }
            return event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            guard let self, self.menuPanel?.isVisible == true else { return }
            // Some menu-bar clicks are delivered through the system UI.
            if !self.isInsideStatusItem(event.locationInWindow) {
                self.closePanel()
            }
        }
    }

    private func stopClickMonitors() {
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
    }

    private func closePanel() {
        stopClickMonitors()
        menuPanel?.orderOut(nil)
    }

    private func installMenus() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit AIYIMA S400 Controller",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        menu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        for (title, selector, key) in [
            ("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")
        ] {
            editMenu.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        editItem.submenu = editMenu
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }
}

@main
enum AIYIMA_S400_ControllerApp {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--verify-presets") {
            do {
                let acp = try ACP()
                let library = try PresetLibrary()
                guard let original = try acp.currentPreset(library) else {
                    throw ControllerError(message: "Start verification from a known factory preset.")
                }
                do {
                    for mode in SpeakerPreset.allCases where mode != original {
                        try acp.applyPreset(mode, library: library)
                        guard try acp.currentPreset(library) == mode else {
                            throw ControllerError(message: "Preset recognition failed.")
                        }
                        print("\(mode.title): all 10 blocks verified.")
                    }
                } catch {
                    try acp.applyPreset(original, library: library)
                    throw error
                }
                try acp.applyPreset(original, library: library)
                print("\(original.title): all 10 blocks verified; initial preset restored.")
                exit(0)
            } catch { print(error.localizedDescription); exit(1) }
        }
        if CommandLine.arguments.contains("--verify-write") {
            do {
                let acp = try ACP()
                guard let original = try acp.discover().first(where: { $0.id == 0x91 && $0.isEQ }), original.values[3] == 0 else {
                    throw ControllerError(message: "Test needs an inactive first pre-EQ band.")
                }
                var draft = original
                draft.values[7] = original.values[7] == 64 ? 0 : 64
                let changed = try acp.apply(draft)
                _ = try acp.apply(original)
                guard changed.values[7] == draft.values[7], try acp.nodeValues(original.id) == original.values else {
                    throw ControllerError(message: "DSP write/restore verification failed.")
                }
                print("DSP write and original-value restore verified.")
                exit(0)
            } catch { print(error.localizedDescription); exit(1) }
        }
        if CommandLine.arguments.contains("--probe") {
            do {
                let acp = try ACP()
                for node in try acp.discover() {
                    print(String(format: "%02X", node.id), node.name, node.values)
                }
                if let output = SpeakerOutput.find() { print("Audio:", output.name, output.volume as Any, output.mute as Any) }
                exit(0)
            } catch { print(error.localizedDescription); exit(1) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--firmware-check"), i+1 < CommandLine.arguments.count {
            do {
                let fw = try Firmware(url: URL(fileURLWithPath: CommandLine.arguments[i+1]))
                print("Firmware CRC valid; \(fw.prompts.count) prompts")
                exit(0)
            } catch { print(error.localizedDescription); exit(1) }
        }
        let application = NSApplication.shared
        let delegate = ControllerAppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) {
            application.run()
        }
    }

}

struct PresentationSettings: View {
    @AppStorage("showTrayIcon") private var showTrayIcon = false
    let onTrayVisibilityChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Appearance") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Show menu bar icon", isOn: Binding(
                        get: { showTrayIcon },
                        set: { visible in
                            showTrayIcon = visible
                            onTrayVisibilityChanged(visible)
                        }
                    ))
                    .toggleStyle(.switch)

                    Text("Quick access to volume and sound modes from the menu bar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
