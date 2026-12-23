import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let minimumSize = NSSize(width: 680, height: 430)
    static let initialSize = NSSize(width: 900, height: 640)
    static let frameAutosaveName = "SpotiSaverSettingsWindow"

    init(root: SettingsView) {
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = []

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.title = (root.navigation.page ?? .overview).rawValue
        window.tabbingMode = .disallowed
        window.contentMinSize = Self.minimumSize

        if !window.setFrameUsingName(Self.frameAutosaveName) {
            window.setContentSize(Self.initialSize)
            window.center()
        }
        window.setFrameAutosaveName(Self.frameAutosaveName)

        hosting.view.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size)
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        showWindow(nil)
        NSApplication.shared.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let content = sender.contentRect(forFrameRect: NSRect(origin: .zero, size: frameSize))
        let clamped = NSRect(
            x: 0, y: 0,
            width: max(content.width, Self.minimumSize.width),
            height: max(content.height, Self.minimumSize.height)
        )
        return sender.frameRect(forContentRect: clamped).size
    }
}

@MainActor
final class SpotiSaverAppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private let navigation = SettingsNavigation()
    private let previewController = FullScreenPreviewController()
    private var windowController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        installMainMenu()

        let root = SettingsView(
            model: model,
            navigation: navigation,
            previewController: previewController
        )
        let controller = SettingsWindowController(root: root)
        self.windowController = controller
        controller.present()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            windowController?.present()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !previewController.isPresenting
    }

    func applicationWillTerminate(_ notification: Notification) {
        previewController.dismiss()
        model.flushConfigSave()
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About SpotiSaver", action: #selector(openAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide SpotiSaver", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SpotiSaver", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openAbout() {
        navigation.selectSidebarPage(.about)
        windowController?.present()
    }
}

@main
struct SpotiSaverEntry {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--sync") {
            let force = args.contains("--force")
            Task { @MainActor in
                let code = await BackgroundSyncScheduler.runHeadlessSync(force: force)
                exit(code)
            }
            dispatchMain()
        }

        let app = NSApplication.shared
        let delegate = SpotiSaverAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
