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
        buildMainMenu()
        if !CommandLine.arguments.contains("--uninstall"), moveToApplicationsIfWanted() { return }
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

    /// A download is opened from wherever it was unzipped, and macOS then runs it from a hidden read-only copy, where
    /// "Open at login" cannot work. On first launch WallX offers to put itself in Applications and reopens from there.
    /// True when the app is about to quit for that.
    private func moveToApplicationsIfWanted() -> Bool {
        let fm = FileManager.default
        let here = Bundle.main.bundleURL
        let path = here.path
        let d = UserDefaults.standard
        guard !path.hasPrefix("/Applications/"), !path.hasPrefix(NSHomeDirectory() + "/Applications/"),
              here.deletingLastPathComponent().lastPathComponent != "build",        // a developer's own build stays where it is
              !d.bool(forKey: "keepOutsideApplications") else { return false }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Move WallX to your Applications folder?"
        a.informativeText = "WallX works best from Applications: it can then open at login and is easy to find. It reopens from there straight away."
        a.addButton(withTitle: "Move to Applications")
        a.addButton(withTitle: "Not Now")
        guard a.runModal() == .alertFirstButtonReturn else { d.set(true, forKey: "keepOutsideApplications"); return false }
        let dest = URL(fileURLWithPath: "/Applications/WallX.app")
        do {
            if fm.fileExists(atPath: dest.path) { try fm.trashItem(at: dest, resultingItemURL: nil) }
            try fm.copyItem(at: here, to: dest)
        } catch {
            let b = NSAlert()
            b.messageText = "WallX couldn’t move itself"
            b.informativeText = "\(error.localizedDescription)\n\nYou can drag WallX into Applications yourself."
            b.runModal()
            return false
        }
        // The copy carries the download's quarantine mark, which would bring the "not opened" warning back.
        let x = Process()
        x.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        x.arguments = ["-dr", "com.apple.quarantine", dest.path]
        x.standardOutput = FileHandle.nullDevice; x.standardError = FileHandle.nullDevice
        try? x.run(); x.waitUntilExit()
        // "Move" means one copy: the download this was opened from is deleted, so the Mac does not list WallX twice.
        if let original = originalBundleURL(), original.path != dest.path, original.pathExtension == "app",
           !original.path.hasPrefix("/Applications/"), Bundle(url: original)?.bundleIdentifier == Bundle.main.bundleIdentifier {
            if (try? fm.removeItem(at: original)) == nil { try? fm.trashItem(at: original, resultingItemURL: nil) }
        }
        // Opened a moment after this copy has gone, so the two are never running together.
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/bin/sh")
        open.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\" --args --show", dest.path]
        try? open.run()
        exit(0)
    }

    /// Where this app really is on disk. A downloaded app runs from a hidden read-only copy, and macOS only tells the
    /// true place through this call.
    private func originalBundleURL() -> URL? {
        typealias Fn = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let symbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL") else { return Bundle.main.bundleURL }
        let original = unsafeBitCast(symbol, to: Fn.self)(Bundle.main.bundleURL as CFURL, nil)?.takeRetainedValue() as URL?
        return original ?? Bundle.main.bundleURL
    }

    /// With its window open WallX is an ordinary app: a WallX menu with Quit (Command-Q), and Close and Minimise.
    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "About WallX", action: #selector(showAbout), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide WallX", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit WallX", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = win
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }

    @objc func showAbout() { AppModel.shared.page = .about; showWindow() }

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
