import AppKit
import IOKit.pwr_mgt
import SpotiSaverCore
import SwiftUI

struct MosaicPreviewView: NSViewRepresentable {
    let config: SpotiSaverConfig
    let manifest: ArtworkManifest
    let swapTrigger: Int

    final class Coordinator {
        var lastSwapTrigger: Int = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MosaicCanvasView {
        let view = MosaicCanvasView(
            frame: NSRect(x: 0, y: 0, width: 620, height: 320),
            config: config,
            manifest: manifest,
            isPreviewSurface: true
        )
        view.startMotion()
        context.coordinator.lastSwapTrigger = swapTrigger
        return view
    }

    func updateNSView(_ nsView: MosaicCanvasView, context: Context) {
        nsView.update(config: config, manifest: manifest)
        if context.coordinator.lastSwapTrigger != swapTrigger {
            context.coordinator.lastSwapTrigger = swapTrigger
            nsView.triggerSingleSwap()
        }
    }

    static func dismantleNSView(_ nsView: MosaicCanvasView, coordinator: Coordinator) {
        nsView.stopMotion()
    }
}

/// Opens a clean, borderless full-screen preview window with display sleep prevented while active.
/// Click or press Esc to close; press Space to trigger a swap.
@MainActor
final class FullScreenPreviewController {
    private var previewWindow: NSWindow?
    private var canvasView: MosaicCanvasView?
    private var keyMonitor: Any?
    private var displaySleepAssertion: IOPMAssertionID = 0

    var isPresenting: Bool { previewWindow != nil }

    isolated deinit {
        releaseDisplayAssertion()
    }

    func present(config: SpotiSaverConfig, manifest: ArtworkManifest) {
        dismiss()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }

        acquireDisplayAssertion()

        let window = PreviewPanel(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = .screenSaver
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let canvas = MosaicCanvasView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            config: config,
            manifest: manifest,
            isPreviewSurface: false
        )
        canvas.autoresizingMask = [.width, .height]

        let container = ClickDismissView(frame: NSRect(origin: .zero, size: screen.frame.size))
        container.onDismiss = { [weak self] in self?.dismiss() }
        container.addSubview(canvas)

        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        canvas.startMotion()

        self.previewWindow = window
        self.canvasView = canvas

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // Esc
                self?.dismiss()
                return nil
            }
            if event.keyCode == 49 { // Space triggers a manual swap for feel testing
                self?.canvasView?.triggerSingleSwap()
                return nil
            }
            return event
        }
    }

    func dismiss() {
        releaseDisplayAssertion()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        canvasView?.stopMotion()
        canvasView = nil
        previewWindow?.orderOut(nil)
        previewWindow = nil
    }

    private func acquireDisplayAssertion() {
        releaseDisplayAssertion()
        var assertionID: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "SpotiSaver Full-Screen Preview" as CFString,
            &assertionID
        )
        if result == kIOReturnSuccess {
            displaySleepAssertion = assertionID
        }
    }

    private func releaseDisplayAssertion() {
        if displaySleepAssertion != 0 {
            IOPMAssertionRelease(displaySleepAssertion)
            displaySleepAssertion = 0
        }
    }
}

private final class PreviewPanel: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class ClickDismissView: NSView {
    var onDismiss: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        onDismiss?()
    }
}
