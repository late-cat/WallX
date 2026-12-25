// App state: the chosen video, where it shows, and the work of keeping the desktop and the lock screen in step.
import AppKit
import AVFoundation
import Combine
import IOKit.ps
import IOKit.pwr_mgt
import ServiceManagement

/// A picture the desktop can show while the video plays on the lock screen only.
struct GalleryItem: Identifiable, Equatable {
    let id: String          // the file path, or "still" for the video's own still frame
    let url: URL?
    let title: String
    var thumb: NSImage?
}

/// What one video takes on disk: its original, and each converted lock screen copy.
struct StorageRow: Identifiable {
    let id: String
    let name: String
    let originalBytes: Int64
    let copies: [(fit: Fit, bytes: Int64)]
    var convertedBytes: Int64 { copies.reduce(0) { $0 + $1.bytes } }
}

/// The pages of the window.
enum Page: String, CaseIterable, Identifiable {
    case wallpaper, library, settings, about
    var id: String { rawValue }
    var title: String { switch self { case .wallpaper: "Wallpaper"; case .library: "Library"; case .settings: "Settings"; case .about: "About" } }
    var icon: String { switch self { case .wallpaper: "photo.tv"; case .library: "film.stack"; case .settings: "gearshape"; case .about: "info.circle" } }
}

/// A video in the library. Its folder holds the original and one converted lock screen file per fit used so far.
struct VideoItem: Identifiable, Equatable {
    let id: String
    var name: String
    var thumb: NSImage?
}

enum Mode: String, CaseIterable, Identifiable {
    case both, lock, desktop
    var id: String { rawValue }
    var title: String { switch self { case .both: "Lock Screen & Desktop"; case .lock: "Lock Screen"; case .desktop: "Desktop" } }
    var usesLock: Bool { self != .desktop }
    var usesDesktopVideo: Bool { self != .lock }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    private let d = UserDefaults.standard

    /// The master switch. Off: no desktop window, Apple's own video back in the slot, nothing running.
    @Published var enabled: Bool { didSet { if enabled != oldValue, !previewOnly { d.set(enabled, forKey: "enabled"); notice = nil; apply() } } }
    var usesLock: Bool { enabled && mode.usesLock }
    var usesDesktopVideo: Bool { enabled && mode.usesDesktopVideo }
    var isBoth: Bool { enabled && mode == .both }
    var isLockOnly: Bool { enabled && mode == .lock }
    var isDesktopOnly: Bool { enabled && mode == .desktop }
    @Published var mode: Mode { didSet { if mode != oldValue, !previewOnly { d.set(mode.rawValue, forKey: "mode"); apply() } } }
    @Published var fit: Fit { didSet { if fit != oldValue, !previewOnly { d.set(fit.rawValue, forKey: "fit"); apply() } } }
    @Published var slotID: String? { didSet { if slotID != oldValue { slotChanged(from: oldValue) } } }
    @Published var pauseOnBattery: Bool { didSet { d.set(pauseOnBattery, forKey: "pauseOnBattery"); updatePower() } }
    @Published var pauseLowPower: Bool { didSet { d.set(pauseLowPower, forKey: "pauseLowPower"); updatePower() } }
    /// How long the display stays on after locking, so the video can be seen. 0 = macOS's own behaviour (about 5 s).
    @Published var lockLitSeconds: Int { didSet { d.set(lockLitSeconds, forKey: "lockLitSeconds") } }
    @Published var userPaused = false { didSet { wall.setPaused(userPaused, reason: "user") } }
    @Published var openAtLogin = false
    @Published private(set) var videoName: String = ""
    @Published private(set) var videos: [VideoItem] = []
    @Published private(set) var currentVideo: String?
    @Published private(set) var thumbnail: NSImage?
    @Published private(set) var desktopImage: URL?
    @Published private(set) var slots: [AerialSlot] = []
    @Published private(set) var lockStatus = ""
    @Published private(set) var lockReady = false
    @Published private(set) var slotSelected: Bool?      // is the slot the wallpaper macOS currently shows? nil = not known yet
    @Published private(set) var progress: Double?        // while converting, 0...1
    @Published private(set) var busyText: String?        // while preparing a video
    @Published var errorText: String?
    @Published var dropTargeted = false
    @Published var page: Page = .wallpaper
    @Published private(set) var libraryBytes = ""
    @Published private(set) var storage: [StorageRow] = []
    var convertedBytes: Int64 { storage.reduce(0) { $0 + $1.convertedBytes } }
    @Published private(set) var gallery: [GalleryItem] = []
    @Published private(set) var lockPicture: URL?        // Desktop mode: the still picture macOS shows on the lock screen
    @Published var notice: String?                       // a short confirmation shown under the gallery

    private var previewOnly = false
    private var previewVideo: String?      // design snapshots can show a single video from the library
    private var cleanedLeftovers = false

    /// For design snapshots: fills the window's state without starting anything or changing any setting.
    func preparePreview(mode: Mode?, state: String?, page: Page? = nil) {
        previewOnly = true
        if let page { self.page = page }
        if let mode { self.mode = mode }
        if state == "off" { enabled = false } else { enabled = true }
        previewVideo = ProcessInfo.processInfo.environment["WALLX_PREVIEW_VIDEO"]
        refreshSlots()
        if let only = previewVideo { currentVideo = only }
        loadLibrary()
        loadGallery()
        lockReady = state != "converting" && state != "empty"
        slotSelected = state == "warning" ? false : true
        lockStatus = state == "converting" ? "Converting for the lock screen…" : "Your video is live on the lock screen."
        if state == "converting" { progress = 0.43 }
        lockPicture = SystemWallpaper.pickedPicture()
        // Snapshots for the README choose their own pictures, so each mode shows what it does.
        let env = ProcessInfo.processInfo.environment
        if let p = env["WALLX_PREVIEW_DESKTOP"] { desktopImage = p.isEmpty ? nil : URL(fileURLWithPath: p) }
        if let p = env["WALLX_PREVIEW_LOCK"] { lockPicture = p.isEmpty ? nil : URL(fileURLWithPath: p) }
        if state == "notice" { notice = "“Sonoma” is now your desktop picture. The lock screen keeps your video." }
        if state == "error" { errorText = "macOS can't read this video format. Use an MP4 or MOV file, or install ffmpeg to convert it automatically." }
    }

    let wall = DesktopWall()
    private var generation = 0
    private var working = false
    private var needsAnotherPass = false
    private var lockTime: Date?
    private var systemStart: (pts: Double, at: Date)?    // where the lock screen video started, from the system log
    private var estimatedStill = 0.0                     // where it will resume, when the log gave no answer
    private var logWatcher: Process?
    private var powerTimer: Timer?
    private var storeTimer: Timer?
    private var slotKey: String?                         // the system setting that means "the video slot is selected"
    private var storeSeen: Date?
    private var pendingKey: String?
    /// Why a wallpaper picked in System Settings could not be moved to the desktop, for the warning.
    @Published private(set) var pickProblem: String?
    private var slotLoggedAt: Date?                      // when the system log last said the slot had just been selected

    // The library: ~/Library/Application Support/WallX/Library/<id>/ with source.<ext> and aerial-<fit>.mov files.
    var libraryRoot: URL {
        let u = Aerials.support.appendingPathComponent("Library")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    func folder(_ id: String) -> URL { libraryRoot.appendingPathComponent(id) }
    func source(of id: String) -> URL? {
        ((try? FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil)) ?? []).first { $0.deletingPathExtension().lastPathComponent == "source" }
    }
    func aerial(of id: String, fit: Fit) -> URL { folder(id).appendingPathComponent("aerial-\(fit.rawValue).mov") }
    var sourceURL: URL? { currentVideo.flatMap { source(of: $0) } }
    private func info(_ id: String) -> [String: Any] { (d.dictionary(forKey: "videoInfo") ?? [:])[id] as? [String: Any] ?? [:] }
    private func setInfo(_ id: String, _ key: String, _ value: Any?) {
        var all = d.dictionary(forKey: "videoInfo") ?? [:]
        var one = all[id] as? [String: Any] ?? [:]
        one[key] = value
        all[id] = one
        d.set(all, forKey: "videoInfo")
    }
    var currentSlot: AerialSlot? { slots.first { $0.id == slotID } }
    var clipSeconds: Double { currentVideo.map { info($0)["clipSeconds"] as? Double ?? 0 } ?? 0 }
    var screenAspect: Double {
        let s = (NSScreen.main ?? NSScreen.screens.first)?.frame.size ?? CGSize(width: 16, height: 10)
        return Double(s.width / s.height)
    }

    private init() {
        enabled = d.object(forKey: "enabled") == nil ? true : d.bool(forKey: "enabled")
        mode = Mode(rawValue: d.string(forKey: "mode") ?? "") ?? .both
        fit = Fit(rawValue: d.string(forKey: "fit") ?? "") ?? .fill
        pauseOnBattery = d.bool(forKey: "pauseOnBattery")
        lockLitSeconds = d.object(forKey: "lockLitSeconds") == nil ? 30 : d.integer(forKey: "lockLitSeconds")
        pauseLowPower = d.object(forKey: "pauseLowPower") == nil ? true : d.bool(forKey: "pauseLowPower")
        currentVideo = d.string(forKey: "currentVideo")
        if let p = d.string(forKey: "desktopImage"), FileManager.default.fileExists(atPath: p) { desktopImage = URL(fileURLWithPath: p) }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    func start() {
        endStrayLogFollowers()
        refreshSlots()
        loadLibrary()
        loadGallery()
        let dn = DistributedNotificationCenter.default()
        dn.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.screenLocked() } }
        dn.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.screenUnlocked() } }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.wall.setPaused(true, reason: "asleep") } }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.wall.setPaused(false, reason: "asleep") } }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.updatePower() } }
        powerTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in Task { @MainActor in self?.updatePower() } }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.loadGallery(); self?.refreshSlots() } }
        slotKey = SystemWallpaper.savedKey()
        storeTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkSystemWallpaper() } }
        updatePower()
        apply()
    }

    // MARK: following the system wallpaper setting
    //
    // The lock screen follows the wallpaper chosen in System Settings, so the video only plays there while the slot is
    // the system wallpaper. When the user picks a still wallpaper in System Settings, WallX shows that picture on the
    // desktop itself and switches the system setting back to the slot: desktop picture and lock screen video together.

    private func checkSystemWallpaper() {
        if isDesktopOnly {
            let m = SystemWallpaper.modified()
            if m != storeSeen { storeSeen = m; let p = SystemWallpaper.pickedPicture(); if p != lockPicture { lockPicture = p; if let p { remember(p) } } }
            return
        }
        guard usesLock, lockReady, !working else { return }
        let m = SystemWallpaper.modified()
        guard m != storeSeen else { return }
        storeSeen = m
        guard let now = SystemWallpaper.currentKey() else { return }
        if isSlot(now) { slotSelected = true; pendingKey = nil; return }
        pendingKey = now
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.settleSystemWallpaper(now) }   // let the choice settle
    }

    private func settleSystemWallpaper(_ key: String) {
        guard pendingKey == key, SystemWallpaper.currentKey() == key, usesLock, lockReady else { return }
        // macOS stores its own default wallpaper without naming it, so a setting WallX cannot read may still be the
        // slot. The wallpaper service's log says so when it is.
        if let t = slotLoggedAt, Date().timeIntervalSince(t) < 6 {
            SystemWallpaper.captureSlotState()
            slotKey = SystemWallpaper.savedKey()
            slotSelected = true
            pendingKey = nil
            return
        }
        slotSelected = false
        switch SystemWallpaper.picked() {
        case .picture(let u):
            pickProblem = nil
            adoptPickedWallpaper(expecting: key, picture: u)
        case .missing(let u):
            // macOS still shows its own copy of the picture, which WallX can read only with Full Disk Access.
            Task.detached(priority: .userInitiated) {
                let copy = SystemWallpaper.recoverCopy(ofMissing: u)
                await MainActor.run {
                    guard let copy else { return }
                    AppModel.shared.pickProblem = nil
                    AppModel.shared.adoptPickedWallpaper(expecting: key, picture: copy)
                }
            }
            pickProblem = "“\(u.deletingPathExtension().lastPathComponent)” was picked in System Settings, but its file is no longer in \(u.deletingLastPathComponent().lastPathComponent), and macOS keeps its own copy locked away, so WallX can’t show it on the desktop. Use a picture whose file is still on this Mac, or go back to your video."
        case .other:
            pickProblem = "A wallpaper that isn’t a still picture was chosen in System Settings, so macOS shows it on the lock screen too. WallX can only move still pictures to the desktop."
        }
    }

    /// Is this system setting the video slot? Either the one remembered from the user's own choice, or the slot by name.
    private func isSlot(_ key: String) -> Bool {
        if let slotKey, key == slotKey { return true }
        if let id = slotID, key == SystemWallpaper.key(forAerial: id) { return true }
        return false
    }

    /// The button on the warning: macOS was switched to another wallpaper, and the user wants the video back.
    func reselectSlot() {
        guard let id = slotID, usesLock, lockReady else { return }
        do {
            try SystemWallpaper.selectSlot(id)
            slotSelected = true
            systemStart = nil; estimatedStill = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.storeSeen = SystemWallpaper.modified() }
        } catch { errorText = "Couldn’t switch the system wallpaper back to the video: \(error.localizedDescription)" }
    }

    private func adoptPickedWallpaper(expecting key: String, picture: URL) {
        guard pendingKey == key, SystemWallpaper.currentKey() == key, usesLock, lockReady, let id = slotID else { return }
        pendingKey = nil
        do {
            try SystemWallpaper.selectSlot(id)
            slotSelected = true
            systemStart = nil; estimatedStill = 0
            if isBoth { mode = .lock }
            setDesktopImage(picture)
            notice = "“\(picture.deletingPathExtension().lastPathComponent)” is now your desktop picture. The lock screen keeps your video."
        } catch {
            errorText = "Couldn’t switch the system wallpaper back to the video: \(error.localizedDescription)"
        }
    }

    /// Called when the system log shows the slot was just selected: that setting is the one to remember.
    private func slotWasSelected() {
        slotLoggedAt = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let now = SystemWallpaper.currentKey() else { return }
            if !self.isSlot(now) { SystemWallpaper.captureSlotState(); self.slotKey = SystemWallpaper.savedKey() }
            self.slotSelected = true
            self.pendingKey = nil
            self.storeSeen = SystemWallpaper.modified()
        }
    }

    func stop() { logWatcher?.terminate(); logWatcher = nil; releaseLit() }

    /// A log follower left behind by a copy of WallX that was force-quit would run forever, so it is ended at launch.
    private func endStrayLogFollowers() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-f", "^/usr/bin/log stream --style compact --predicate process == .WallpaperAerialsExtension"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    // MARK: choosing things

    func refreshSlots() {
        slots = Aerials.downloadedSlots()
        if currentSlot == nil {
            let saved = d.string(forKey: "slotID")
            slotID = (slots.first { Aerials.isOurs($0) } ?? slots.first { $0.id == saved } ?? slots.first)?.id
        }
    }

    /// Reads the library from disk, newest first, and makes thumbnails.
    func loadLibrary() {
        let fm = FileManager.default
        if !cleanedLeftovers, !previewOnly {       // files left by a conversion that was interrupted
            cleanedLeftovers = true
            if let e = fm.enumerator(at: libraryRoot, includingPropertiesForKeys: nil) {
                for case let u as URL in e where u.lastPathComponent.hasPrefix("converting-") || u.lastPathComponent.hasSuffix(".partial.mov") { try? fm.removeItem(at: u) }
            }
        }
        let order = d.stringArray(forKey: "videoOrder") ?? []
        var items: [VideoItem] = []
        for id in order where source(of: id) != nil && (previewVideo == nil || previewVideo == id) {
            items.append(VideoItem(id: id, name: info(id)["name"] as? String ?? "Video", thumb: videos.first { $0.id == id }?.thumb))
        }
        videos = items
        if currentVideo == nil || !items.contains(where: { $0.id == currentVideo }) { currentVideo = items.first?.id }
        videoName = videos.first { $0.id == currentVideo }?.name ?? ""
        refreshLibrarySize()
        for item in items where item.thumb == nil {
            guard let src = source(of: item.id) else { continue }
            let cached = folder(item.id).appendingPathComponent("thumb.jpg")
            if let img = NSImage(contentsOf: cached) { setThumb(item.id, img); continue }
            Task {
                let gen = AVAssetImageGenerator(asset: AVURLAsset(url: src))
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 960, height: 960)
                guard let (cg, _) = try? await gen.image(at: CMTime(seconds: 1, preferredTimescale: 600)) else { return }
                let img = NSImage(cgImage: cg, size: .zero)
                if let data = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) { try? data.write(to: cached) }
                setThumb(item.id, img)
            }
        }
        _ = fm
    }

    private func setThumb(_ id: String, _ img: NSImage) {
        if let i = videos.firstIndex(where: { $0.id == id }) { videos[i].thumb = img }
        if id == currentVideo {
            thumbnail = img
            if let i = gallery.firstIndex(where: { $0.id == "still" }) { gallery[i].thumb = img }
        }
    }

    /// Adds a video to the library and switches to it.
    func importVideo(_ url: URL) {
        errorText = nil
        busyText = "Adding video…"
        Task {
            do {
                let fm = FileManager.default
                let id = String(UUID().uuidString.prefix(8))
                try fm.createDirectory(at: folder(id), withIntermediateDirectories: true)
                let readable = await Converter.canRead(url)
                let dest = folder(id).appendingPathComponent("source." + (readable ? url.pathExtension.lowercased() : "mp4"))
                do {
                    if readable { try fm.copyItem(at: url, to: dest) } else { try await Converter.makeReadableCopy(of: url, to: dest) }
                } catch { try? fm.removeItem(at: folder(id)); throw error }
                setInfo(id, "name", url.deletingPathExtension().lastPathComponent)
                d.set([id] + (d.stringArray(forKey: "videoOrder") ?? []), forKey: "videoOrder")
                busyText = nil
                selectVideo(id)
            } catch {
                busyText = nil
                errorText = error.localizedDescription
            }
        }
    }

    func selectVideo(_ id: String) {
        currentVideo = id
        d.set(id, forKey: "currentVideo")
        thumbnail = videos.first { $0.id == id }?.thumb
        loadLibrary()
        loadGallery()
        apply()
    }

    func removeVideo(_ id: String) {
        d.set((d.stringArray(forKey: "videoOrder") ?? []).filter { $0 != id }, forKey: "videoOrder")
        var all = d.dictionary(forKey: "videoInfo") ?? [:]; all[id] = nil; d.set(all, forKey: "videoInfo")
        let wasCurrent = id == currentVideo
        try? FileManager.default.removeItem(at: folder(id))
        if wasCurrent { currentVideo = nil; d.removeObject(forKey: "currentVideo"); thumbnail = nil }
        loadLibrary()
        if wasCurrent {
            if let next = currentVideo { selectVideo(next) } else { apply() }
        }
    }

    /// The fits a video has been converted for, and the disk space its folder uses.
    func summary(of id: String) -> String {
        let fits = Fit.allCases.filter { FileManager.default.fileExists(atPath: aerial(of: id, fit: $0).path) }.map(\.title)
        let size = ByteCountFormatter.string(fromByteCount: Self.bytes(in: folder(id)), countStyle: .file)
        return fits.isEmpty ? "Not converted yet · \(size)" : "Converted: \(fits.joined(separator: ", ")) · \(size)"
    }

    nonisolated private static func bytes(in dir: URL) -> Int64 {
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let u as URL in e { total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        }
        return total
    }

    nonisolated private static func size(_ url: URL) -> Int64 { Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }

    /// Measures the library in the background: the total, and each video's original and converted copies.
    func refreshLibrarySize() {
        let root = libraryRoot
        let items = videos.map { v in (v.id, v.name, source(of: v.id), Fit.allCases.map { ($0, aerial(of: v.id, fit: $0)) }) }
        Task.detached(priority: .utility) {
            let rows = items.map { id, name, src, aerials in
                StorageRow(id: id, name: name, originalBytes: src.map(Self.size) ?? 0,
                           copies: aerials.compactMap { fit, url in FileManager.default.fileExists(atPath: url.path) ? (fit, Self.size(url)) : nil })
            }
            let single = await MainActor.run { AppModel.shared.previewVideo != nil }
            let total = single ? rows.reduce(0) { $0 + $1.originalBytes + $1.convertedBytes } : Self.bytes(in: root)
            let text = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            await MainActor.run { AppModel.shared.libraryBytes = text; AppModel.shared.storage = rows }
        }
    }

    /// Deletes one converted copy. It is made again, once, the next time that video is used with that fit.
    func removeConverted(_ id: String, fit: Fit) {
        guard !working else { errorText = "WallX is converting a video. Try again when it has finished."; return }
        try? FileManager.default.removeItem(at: aerial(of: id, fit: fit))
        setInfo(id, "converted-" + fit.rawValue, nil)
        refreshLibrarySize()
    }

    /// Asks first: removing a video deletes WallX's copy of it and its converted copies.
    func confirmRemoveVideo(_ id: String) {
        let name = videos.first { $0.id == id }?.name ?? "this video"
        let a = NSAlert()
        a.messageText = "Remove “\(name)” from the library?"
        a.informativeText = "WallX deletes its copy of the video and the converted copies. The file you added it from is not touched."
        a.addButton(withTitle: "Remove")
        a.addButton(withTitle: "Cancel")
        a.alertStyle = .warning
        if a.runModal() == .alertFirstButtonReturn { removeVideo(id) }
    }

    /// Deletes the converted lock screen copies. They are made again, once, when next needed.
    func clearConverted() {
        guard !working else { errorText = "WallX is converting a video. Try again when it has finished."; return }
        var all = d.dictionary(forKey: "videoInfo") ?? [:]
        for v in videos {
            for f in Fit.allCases { try? FileManager.default.removeItem(at: aerial(of: v.id, fit: f)) }
            var one = all[v.id] as? [String: Any] ?? [:]
            for f in Fit.allCases { one["converted-" + f.rawValue] = nil }
            all[v.id] = one
        }
        d.set(all, forKey: "videoInfo")
        refreshLibrarySize()
        objectWillChange.send()
    }

    /// Desktop mode: the lock screen follows the macOS wallpaper, which the official API can set to a picture.
    func setLockPicture(_ picked: URL) {
        let url = keep(picked)
        do {
            for screen in NSScreen.screens { try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:]) }
            lockPicture = url
            remember(url)
        } catch { errorText = "Couldn’t set the lock screen picture: \(error.localizedDescription)" }
    }

    /// Pictures the user chooses are copied into WallX's own folder, like videos. Reading them again from Downloads
    /// or the Desktop on a later launch would make macOS ask for access to that folder.
    private func keep(_ url: URL) -> URL {
        let pictures = Aerials.support.appendingPathComponent("Pictures")
        if url.path.hasPrefix("/System/") || url.path.hasPrefix("/Library/") || url.path.hasPrefix(pictures.path) { return url }
        try? FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        let dest = pictures.appendingPathComponent(url.lastPathComponent)
        if !FileManager.default.fileExists(atPath: dest.path) {
            do { try FileManager.default.copyItem(at: url, to: dest) } catch { return url }
        }
        return dest
    }

    private func remember(_ url: URL) {
        var recent = (d.stringArray(forKey: "recentPictures") ?? []).filter { $0 != url.path }
        recent.insert(url.path, at: 0)
        d.set(Array(recent.prefix(10)), forKey: "recentPictures")
        loadGallery()
    }

    func setDesktopImage(_ picked: URL?) {
        let url = picked.map(keep)
        desktopImage = url
        d.set(url?.path, forKey: "desktopImage")
        if let url { remember(url) }     // for the gallery
        apply()
    }

    /// The video's still frame and the pictures used before.
    func loadGallery() {
        let fm = FileManager.default
        var items = [GalleryItem(id: "still", url: nil, title: "Video still", thumb: thumbnail)]
        for p in d.stringArray(forKey: "recentPictures") ?? [] where fm.fileExists(atPath: p) {
            let u = URL(fileURLWithPath: p)
            items.append(GalleryItem(id: p, url: u, title: u.deletingPathExtension().lastPathComponent, thumb: nil))
        }
        let old = Dictionary(uniqueKeysWithValues: gallery.compactMap { g in g.thumb.map { (g.id, $0) } })
        gallery = items.map { var g = $0; if g.thumb == nil { g.thumb = old[g.id] }; return g }
        let missing = gallery.filter { $0.thumb == nil && $0.url != nil }
        Task.detached(priority: .utility) {
            for item in missing {
                guard let u = item.url, let src = CGImageSourceCreateWithURL(u as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 360, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { continue }
                let img = NSImage(cgImage: cg, size: .zero)
                await MainActor.run {
                    if let i = AppModel.shared.gallery.firstIndex(where: { $0.id == item.id }) { AppModel.shared.gallery[i].thumb = img }
                }
            }
        }
    }

    // MARK: applying

    func apply() {
        if previewOnly { return }      // a design snapshot must never touch the wallpaper
        // desktop
        if usesDesktopVideo, let s = sourceURL { wall.show(.video(s), fit: fit) }
        else if isLockOnly, let img = desktopImage { wall.show(.image(img), fit: fit) }
        else { wall.show(.none, fit: fit) }
        wall.setAlpha(1)
        updateLogWatcher()
        // lock screen
        generation += 1
        if working { needsAnotherPass = true } else { working = true; Task { await syncLockScreen() } }   // one pass at a time, claimed before the task starts
    }

    private func slotChanged(from old: String?) {
        d.set(slotID, forKey: "slotID")
        slotSelected = nil
        storeSeen = nil
        if old != nil { try? FileManager.default.removeItem(at: SystemWallpaper.savedSlotState); slotKey = nil }
        guard let old, old != slotID, let previous = slots.first(where: { $0.id == old }), Aerials.isOurs(previous) else { apply(); return }
        try? Aerials.restore(previous)       // give the old slot its own video back
        d.removeObject(forKey: "installedSignature")
        apply()
    }

    private var aspectText: String { String(format: "%.3f", screenAspect) }

    private func syncLockScreen() async {
        defer {
            if needsAnotherPass { needsAnotherPass = false; Task { await syncLockScreen() } } else { working = false }
        }
        let gen = generation
        refreshSlots()
        guard let slot = currentSlot else {
            lockReady = false
            lockStatus = usesLock ? "Download any video wallpaper in System Settings → Wallpaper first (Landscape, Cityscape, Underwater or Earth)." : ""
            return
        }
        do {
            guard usesLock, let source = sourceURL else {
                if Aerials.isOurs(slot) {
                    try Aerials.restore(slot)
                    d.removeObject(forKey: "installedSignature")
                    // The Mac goes back to the wallpaper it showed before WallX chose the video slot, if it is still on the slot.
                    if let now = SystemWallpaper.currentKey(), isSlot(now), SystemWallpaper.restorePrevious() { storeSeen = nil }
                    else { await reloadWallpaper() }
                }
                lockReady = false
                lockStatus = !enabled ? "WallX is off." : (sourceURL == nil ? "Choose a video to begin." : "The lock screen shows your normal wallpaper.")
                return
            }
            guard let id = currentVideo else { return }
            let fitNow = fit, aspect = screenAspect, out = aerial(of: id, fit: fitNow)
            // Each video is converted once per fit and kept, so switching back is instant.
            if (info(id)["converted-" + fitNow.rawValue] as? String) != aspectText || !FileManager.default.fileExists(atPath: out.path) {
                lockReady = false
                lockStatus = "Converting for the lock screen…"
                progress = 0
                let backup = try Aerials.ensureBackup(slot)
                let maxBytes = Double(((try? FileManager.default.attributesOfItem(atPath: backup.path))?[.size] as? Int) ?? 600_000_000) - 1_000_000
                let partial = folder(id).appendingPathComponent("converting-\(UUID().uuidString.prefix(6)).mov")
                let result = try await Task.detached(priority: .userInitiated) {
                    try await Converter.convert(input: source, output: partial, fit: fitNow, screenAspect: aspect, maxBytes: maxBytes,
                                                isCancelled: { false }) { p in
                        Task { @MainActor in if AppModel.shared.generation == gen { AppModel.shared.progress = p } }
                    }
                }.value
                progress = nil
                try? FileManager.default.removeItem(at: out)
                try FileManager.default.moveItem(at: partial, to: out)
                setInfo(id, "converted-" + fitNow.rawValue, aspectText)
                setInfo(id, "clipSeconds", result.clipSeconds)
                refreshLibrarySize()
                guard gen == generation else { return }     // settings changed meanwhile; the finished file is kept for later
            }
            guard await Converter.canRead(out) else {      // never install a file macOS could not play
                try? FileManager.default.removeItem(at: out)
                setInfo(id, "converted-" + fitNow.rawValue, nil)
                throw WallError("The converted video was damaged. Please try again.")
            }
            let installed = "\(id)|\(fitNow.rawValue)|\(aspectText)|\(slot.id)"
            if !Aerials.isOurs(slot) || d.string(forKey: "installedSignature") != installed {
                lockStatus = "Installing…"
                try Aerials.install(video: out, into: slot)
                d.set(installed, forKey: "installedSignature")
                await reloadWallpaper()
            }
            if let now = SystemWallpaper.currentKey(), !isSlot(now) {
                try SystemWallpaper.selectSlot(slot.id)     // macOS was showing something else: WallX chooses the video slot itself
                systemStart = nil; estimatedStill = 0
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            storeSeen = SystemWallpaper.modified()
            slotSelected = true
            lockReady = true
            lockStatus = "Your video is live on the lock screen."
        } catch is CancellationError {
            progress = nil
        } catch {
            progress = nil
            lockReady = false
            lockStatus = "Lock screen is not set up."
            errorText = error.localizedDescription
        }
    }

    private func reloadWallpaper() async {
        await Task.detached { Aerials.reloadSystemWallpaper() }.value
        systemStart = nil
        estimatedStill = 0
    }

    func openWallpaperSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") { NSWorkspace.shared.open(u) }
    }

    /// Settings → Uninstall: puts the Mac back as it was, deletes WallX's own data, moves the app to the Bin and quits.
    func uninstall() {
        let a = NSAlert()
        a.messageText = "Uninstall WallX?"
        a.informativeText = "Your Mac goes back to the wallpaper it had before. WallX deletes its library and settings, moves itself to the Bin and quits. The videos you added from elsewhere are not touched."
        a.addButton(withTitle: "Uninstall")
        a.addButton(withTitle: "Cancel")
        a.alertStyle = .warning
        guard a.runModal() == .alertFirstButtonReturn else { return }
        enabled = false                                   // Apple's video and the previous wallpaper go back
        Task { @MainActor in
            for _ in 0..<480 {                            // a conversion under way is allowed to finish first
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !working { break }
            }
            try? await SMAppService.mainApp.unregister()
            stop()
            let fm = FileManager.default
            try? fm.removeItem(at: Aerials.support)
            if let id = Bundle.main.bundleIdentifier { d.removePersistentDomain(forName: id); d.synchronize() }
            if (try? fm.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)) == nil {
                let b = NSAlert()
                b.messageText = "WallX is switched off and its data is deleted"
                b.informativeText = "To finish, drag WallX to the Bin."
                b.runModal()
            }
            exit(0)
        }
    }

    func setOpenAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch {
            errorText = Bundle.main.bundlePath.hasPrefix("/Applications/")
                ? "Couldn’t change the login setting: \(error.localizedDescription)"
                : "Move WallX to your Applications folder, open it from there, then turn this on."
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: power

    private func updatePower() {
        var onBattery = false
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
            onBattery = (type as String) == kIOPMBatteryPowerKey
        }
        wall.setPaused(pauseOnBattery && onBattery, reason: "battery")
        wall.setPaused(pauseLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled, reason: "lowpower")
    }

    // MARK: lock screen and desktop in step
    //
    // On the lock screen the system plays the video from where it last stopped. On unlock it slows it to a stop, which
    // looks like stutter on a desktop that should stay live. So when both are live, the desktop window fades in over the
    // system's picture, already playing from the same moment of the video.

    private var following = false          // the desktop video is running, unseen, in step with the lock screen
    private var followEnd: DispatchWorkItem?
    private let rampUpLoss = 0.5           // the system eases in from a standstill, so it shows about half a second less

    /// Where the lock screen video is now, from where and when the system started it.
    private func systemPosition(at now: Date) -> Double {
        var start = estimatedStill, since = lockTime ?? now
        if let s = systemStart, let locked = lockTime, s.at > locked.addingTimeInterval(-3) { start = s.pts; since = s.at }
        return start + max(0, now.timeIntervalSince(since) - rampUpLoss)
    }

    private func note(_ text: String) {     // a small diary of handoffs, for tuning
        let line = String(format: "%.3f ", Date().timeIntervalSince1970) + text + "\n"
        let url = Aerials.support.appendingPathComponent("handoff.log")
        if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: url) }
    }

    // macOS turns the display off about 5 s after locking if nothing is touched. Like a video player, WallX may ask
    // for the display to stay on, here only for a set time after locking, and only when the video is on the lock screen.
    private var litAssertion: IOPMAssertionID = 0
    private var litEnd: DispatchWorkItem?

    private func keepLockScreenLit() {
        releaseLit()
        guard usesLock, lockReady, slotSelected != false, lockLitSeconds > 0 else { return }
        var id: IOPMAssertionID = 0
        let ok = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                             "WallX: lock screen video" as CFString, &id) == kIOReturnSuccess
        note("lock lit \(lockLitSeconds)s assertion=\(ok)")
        guard ok else { return }
        litAssertion = id
        let end = DispatchWorkItem { [weak self] in self?.releaseLit() }
        litEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(lockLitSeconds), execute: end)
    }

    private func releaseLit() {
        litEnd?.cancel(); litEnd = nil
        if litAssertion != 0 { IOPMAssertionRelease(litAssertion); litAssertion = 0 }
    }

    private func screenLocked() {
        lockTime = Date()
        keepLockScreenLit()
        guard isBoth, lockReady, clipSeconds > 0 else { wall.setPaused(true, reason: "locked"); return }
        wall.setAlpha(0, duration: 0.25)     // a short dissolve to the system's picture, not a cut
        // For the first 45 s of a lock the desktop video keeps running in step with the lock screen, so that on unlock
        // it only has to fade in. The system's start position arrives in its log a moment after the lock.
        following = true
        wall.ignoreVisibility = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.following else { return }
            let fresh = self.systemStart.map { s in s.at > (self.lockTime ?? Date()).addingTimeInterval(-3) } ?? false
            let target = self.systemPosition(at: Date()) + 0.10
            self.note("lock follow \(fresh ? "exact" : "estimate") target=\(String(format: "%.3f", target))")
            self.wall.seek(to: target.truncatingRemainder(dividingBy: self.clipSeconds)) {}
        }
        followEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in
            guard let self, self.following else { return }
            self.following = false
            self.wall.ignoreVisibility = false
            self.wall.setPaused(true, reason: "locked")
        }
        followEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 45, execute: end)
    }

    private func screenUnlocked() {
        let now = Date()
        releaseLit()
        followEnd?.cancel()
        wall.setPaused(false, reason: "locked")
        guard isBoth, lockReady, clipSeconds > 0, lockTime != nil else { following = false; wall.ignoreVisibility = false; wall.setAlpha(1); return }
        let position = systemPosition(at: now)
        estimatedStill = position + 1.7     // it keeps moving for about 1.7 s of video while it slows down
        let wanted = position.truncatingRemainder(dividingBy: clipSeconds)
        if following {
            following = false
            var drift = wall.currentTime.truncatingRemainder(dividingBy: clipSeconds) - wanted
            if drift > clipSeconds / 2 { drift -= clipSeconds } else if drift < -clipSeconds / 2 { drift += clipSeconds }
            note("unlock following drift=\(String(format: "%.3f", drift)) position=\(String(format: "%.3f", position))")
            if abs(drift) > 0.15 {
                wall.seek(to: (position + 0.10).truncatingRemainder(dividingBy: clipSeconds)) { [weak self] in self?.wall.setAlpha(1, duration: 0.25); self?.wall.ignoreVisibility = false }
            } else {
                wall.setAlpha(1, duration: 0.25)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.wall.ignoreVisibility = false }
            }
        } else {
            wall.ignoreVisibility = false
            note("unlock seek position=\(String(format: "%.3f", position))")
            wall.seek(to: (position + 0.12).truncatingRemainder(dividingBy: clipSeconds)) { [weak self] in self?.wall.setAlpha(1, duration: 0.35) }
        }
    }

    /// Follows the system wallpaper helper's log for two facts:
    ///   "Start timebase at 6.333333"                 where the lock screen video started playing
    ///   "Selected aerial ids did change: <..> -> <assetIDs: [ID]>"   which video wallpaper macOS has selected
    private static let logPredicate = "process == \"WallpaperAerialsExtension\" AND subsystem == \"com.apple.wallpaper\" AND ((category == \"video-player\" AND (eventMessage CONTAINS \"Start timebase at\" OR eventMessage CONTAINS \"RAMP-DOWN switch from level 1\")) OR (category == \"aerial-assets\" AND eventMessage CONTAINS \"Selected aerial ids did change\"))"

    private func updateLogWatcher() {
        let wanted = usesLock && sourceURL != nil
        if !wanted { logWatcher?.terminate(); logWatcher = nil; return }
        guard logWatcher == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["stream", "--style", "compact", "--predicate", Self.logPredicate]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { h in
            guard let text = String(data: h.availableData, encoding: .utf8) else { return }
            let at = Date()
            for line in text.split(separator: "\n") { Task { @MainActor in AppModel.shared.readLogLine(String(line), at: at) } }
        }
        do { try p.run(); logWatcher = p } catch { logWatcher = nil }
    }

    private static let logTime: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    private func readLogLine(_ line: String, at received: Date, live: Bool = true) {
        // The log's own timestamp is exact; the line itself can arrive up to a second late.
        let at = (line.count >= 23 ? Self.logTime.date(from: String(line.prefix(23))) : nil) ?? received
        if let r = line.range(of: "Start timebase at "), let v = Double(line[r.upperBound...].trimmingCharacters(in: .whitespaces)) {
            systemStart = (v, at)
            note("system start pts=\(String(format: "%.3f", v)) at=\(String(format: "%.3f", at.timeIntervalSince1970))")
            // After a quick re-lock macOS starts its video a second or two late. The desktop video, already running
            // unseen, is lined up again on the real start.
            if live, following, clipSeconds > 0 {
                let target = systemPosition(at: Date()) + 0.10
                note("lock realign target=\(String(format: "%.3f", target))")
                wall.seek(to: target.truncatingRemainder(dividingBy: clipSeconds)) {}
            }
        } else if line.contains("RAMP-DOWN switch from level 1"), let r = line.range(of: "at originalPTS "), let v = Double(line[r.upperBound...].trimmingCharacters(in: .whitespaces)) {
            note("system slowing pts=\(String(format: "%.3f", v)) at=\(String(format: "%.3f", at.timeIntervalSince1970))")     // the true position about a second after unlock, to check the estimate
        } else if line.contains("Selected aerial ids did change"), let r = line.range(of: "-> ", options: .backwards), let id = slotID {
            let selected = line[r.upperBound...].uppercased().contains(id.uppercased())
            if live, selected { slotWasSelected() }
        }
    }
}
