import AppKit
import ScreenSaver

/// Native macOS `ScreenSaverView` principal class for `SpotiSaver.saver`.
@objc(SpotiSaverView)
@MainActor
public final class SpotiSaverView: ScreenSaverView {
    private var canvasView: MosaicCanvasView?
    private var distributedObserver: NSObjectProtocol?
    private var stopObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var fallbackSheetWindow: NSWindow?

    public override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        animationTimeInterval = 1.0 / 30.0
        wantsLayer = true

        let canvas = MosaicCanvasView(
            frame: bounds,
            config: SpotiSaverConfig.load(),
            manifest: ArtworkManifest.load(),
            isPreviewSurface: isPreview
        )
        canvas.autoresizingMask = [.width, .height]
        addSubview(canvas)
        canvasView = canvas

        let distributed = DistributedNotificationCenter.default()
        distributedObserver = distributed.addObserver(
            forName: SpotiSaverStorage.updateNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.canvasView?.reloadFromDisk()
            }
        }

        // Prevent macOS 14–27 `legacyScreenSaver` zombie memory leaks when exiting full-screen saver.
        if !isPreview {
            stopObserver = distributed.addObserver(
                forName: Notification.Name("com.apple.screensaver.willstop"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.canvasView?.stopMotion()
                    exit(0)
                }
            }

            sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.canvasView?.stopMotion()
                    exit(0)
                }
            }
        }
    }

    isolated deinit {
        let distributed = DistributedNotificationCenter.default()
        if let distributedObserver { distributed.removeObserver(distributedObserver) }
        if let stopObserver { distributed.removeObserver(stopObserver) }
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
    }

    public override func layout() {
        super.layout()
        canvasView?.frame = bounds
    }

    public override func startAnimation() {
        super.startAnimation()
        canvasView?.reloadFromDisk()
        canvasView?.startMotion()
    }

    public override func stopAnimation() {
        canvasView?.stopMotion()
        super.stopAnimation()
    }

    public override var hasConfigureSheet: Bool { true }

    public override var configureSheet: NSWindow? {
        if let existing = fallbackSheetWindow { return existing }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 156),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "SpotiSaver"

        let container = NSView(frame: window.contentRect(forFrameRect: window.frame))
        let label = NSTextField(wrappingLabelWithString: "Configure Spotify, streaming history imports, and tile appearance in the SpotiSaver app.")
        label.font = .systemFont(ofSize: 13)
        label.frame = NSRect(x: 24, y: 68, width: 332, height: 56)

        let openButton = NSButton(title: "Open SpotiSaver", target: self, action: #selector(openCompanionApp))
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"
        openButton.frame = NSRect(x: 204, y: 20, width: 152, height: 32)

        let closeButton = NSButton(title: "Done", target: self, action: #selector(closeConfigureSheet))
        closeButton.bezelStyle = .rounded
        closeButton.frame = NSRect(x: 120, y: 20, width: 76, height: 32)

        container.addSubview(label)
        container.addSubview(openButton)
        container.addSubview(closeButton)
        window.contentView = container
        fallbackSheetWindow = window
        return window
    }

    @objc private func openCompanionApp() {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "local.bugar.spotisaver") {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
        closeConfigureSheet()
    }

    @objc private func closeConfigureSheet() {
        guard let window = fallbackSheetWindow else { return }
        window.sheetParent?.endSheet(window, returnCode: .OK)
    }
}
