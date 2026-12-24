import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var hostingController: NSHostingController<PopoverContentView>!
    private let appState = AppState()
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.toolTip = appState.strings.statusBarTooltip
        }
        updateStatusIcon(isActive: false)

        let rootView = PopoverContentView(appState: appState)
        hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentSize = .zero
        popover.contentViewController = hostingController

        appState.onStatusIconNeedsUpdate = { [weak self] active in
            self?.updateStatusIcon(isActive: active)
        }
        appState.onLanguageChange = { [weak self] _ in
            self?.updateStatusTooltip()
        }

        installSignalHandlers()
        appState.startOnLaunchIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.shutdown()
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            let screenHeight = button.window?.screen?.visibleFrame.height
                ?? NSScreen.main?.visibleFrame.height
                ?? 800
            appState.maxPopoverHeight = max(420, screenHeight - 48)
            hostingController.view.layoutSubtreeIfNeeded()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate()
            popover.contentViewController?.view.window?.makeKey()
            DispatchQueue.main.async { [weak self] in
                self?.popover.contentViewController?.view.window?.makeKey()
            }
        }
    }

    private func updateStatusTooltip() {
        statusItem?.button?.toolTip = appState.strings.statusBarTooltip
    }

    private func updateStatusIcon(isActive: Bool) {
        guard let button = statusItem?.button else { return }
        let symbolName = isActive ? "hifispeaker.fill" : "hifispeaker"
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "BassBooster")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
    }

    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                self?.appState.shutdown()
                NSApplication.shared.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
