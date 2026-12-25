// WallX: any video as a live wallpaper on the Mac's lock screen and desktop.
import AppKit
import Combine
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "play.rectangle.fill", accessibilityDescription: "WallX")
        statusItem.button?.toolTip = "WallX live wallpaper"
        // A second launch (from Finder, Spotlight or `open`) asks the running copy to show its window.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.latecat.wallx.show"), object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.showWindow() } }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        AppModel.shared.start()
        // `kill` and logout send SIGTERM, which skips applicationWillTerminate; this lets the app clean up first.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { AppModel.shared.stop(); exit(0) }
        term.resume()
        termSource = term
        let args = CommandLine.arguments
        // `--uninstall` puts the Mac back as it was (Apple's video restored, login item removed) and quits,
        // ready for the app and its folder to be deleted.
        if args.contains("--uninstall") {
            AppModel.shared.enabled = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                try? SMAppService.mainApp.unregister()
                AppModel.shared.stop()
                exit(0)
            }
            return
        }
        // `--import <path>` chooses a video from the command line; with no video yet, the window opens.
        if let i = args.firstIndex(of: "--import"), i + 1 < args.count { AppModel.shared.importVideo(URL(fileURLWithPath: args[i + 1])) }
        if AppModel.shared.sourceURL == nil || args.contains("--show") { showWindow() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let m = AppModel.shared
        menu.addItem(withTitle: "Open WallX…", action: #selector(showWindow), keyEquivalent: ",").target = self
        menu.addItem(withTitle: m.enabled ? "Turn Live Wallpaper Off" : "Turn Live Wallpaper On", action: #selector(toggleEnabled), keyEquivalent: "").target = self
        if m.usesDesktopVideo, m.sourceURL != nil {
            menu.addItem(withTitle: m.userPaused ? "Resume Desktop Video" : "Pause Desktop Video", action: #selector(togglePause), keyEquivalent: "p").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit WallX", action: #selector(quit), keyEquivalent: "q").target = self
    }

    /// While the window is open WallX has a Dock icon, so it is easy to find; closed, it lives in the menu bar only.
    @objc func showWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "WallX"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true              // the sidebar runs to the top, as in other Mac apps
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: MainView())
            w.contentMinSize = NSSize(width: 840, height: 560)
            w.collectionBehavior = [.fullScreenNone]         // the green button zooms the window instead of going full screen
            w.setFrameAutosaveName("WallXMain")
            if w.frame.width < 840 { w.setContentSize(NSSize(width: 980, height: 700)) }
            w.center()
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        // WallX keeps running in the menu bar; opening the app again from Finder or Spotlight brings the window back.
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    @objc func toggleEnabled() { AppModel.shared.enabled.toggle() }
    @objc func togglePause() { AppModel.shared.userPaused.toggle() }
    @objc func quit() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func application(_ application: NSApplication, open urls: [URL]) { showWindow() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { AppModel.shared.stop() }
}

/// `--snapshot <png> [both|lock|desktop] [state]` draws the settings window into a picture and quits, without touching
/// the wallpaper. It lets the design be checked without screen-recording permission.
@MainActor func renderSnapshot(to path: String, mode: String?, state: String?, page: String?) {
    let m = AppModel.shared
    m.preparePreview(mode: mode.flatMap(Mode.init(rawValue:)), state: state, page: page.flatMap(Page.init(rawValue:)))
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
        let host = NSHostingView(rootView: MainView().environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = NSRect(x: 0, y: 0, width: 980, height: CGFloat(Double(ProcessInfo.processInfo.environment["WALLX_SNAPSHOT_HEIGHT"] ?? "") ?? 700))
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 1)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        exit(0)
    }
}

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        renderSnapshot(to: args[i + 1], mode: i + 2 < args.count ? args[i + 2] : nil, state: i + 3 < args.count ? args[i + 3] : nil, page: i + 4 < args.count ? args[i + 4] : nil)
        app.run()
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
