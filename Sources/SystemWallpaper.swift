// What macOS itself is set to show. The lock screen video only plays while the system wallpaper is the video slot, so
// WallX remembers that setting and can put it back after the user picks a still wallpaper in System Settings.
import AppKit

enum SystemWallpaper {
    static var store: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    }
    static var savedSlotState: URL { Aerials.support.appendingPathComponent("slot-state.plist") }
    /// What the Mac showed before WallX switched it to the video slot, put back when WallX is turned off.
    static var previousState: URL { Aerials.support.appendingPathComponent("previous-wallpaper.plist") }
    static let aerialProvider = "com.apple.wallpaper.choice.aerials"

    static func modified() -> Date? { (try? FileManager.default.attributesOfItem(atPath: store.path))?[.modificationDate] as? Date }

    /// A string naming what the desktop is set to show, without the timestamps macOS keeps rewriting.
    static func choiceKey(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), let root = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return nil }
        var parts: [String] = []
        func walk(_ x: Any, _ path: String) {
            guard let d = x as? [String: Any] else { return }
            if let desktop = d["Desktop"] as? [String: Any], let content = desktop["Content"] as? [String: Any], let choices = content["Choices"] as? [[String: Any]] {
                for c in choices {
                    var config = (c["Configuration"] as? Data)?.base64EncodedString() ?? ""
                    if let data = c["Configuration"] as? Data, let inner = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                       let asset = inner["assetID"] as? String { config = "aerial:" + asset.uppercased() }
                    let files = (c["Files"] as? [Any])?.count ?? 0
                    parts.append("\(path)|\(c["Provider"] as? String ?? "")|\(config)|\(files)")
                }
            }
            for (k, v) in d where k != "Desktop" && k != "Idle" { walk(v, path + "/" + k) }
        }
        walk(root, "")
        return parts.sorted().joined(separator: "\n")
    }

    static func currentKey() -> String? { choiceKey(of: store) }

    /// The key the present setting would have with the given video wallpaper chosen everywhere.
    static func key(forAerial assetID: String) -> String? {
        guard let key = currentKey() else { return nil }
        let lines = key.split(separator: "\n").map { line -> String in
            let path = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return "\(path)|\(aerialProvider)|aerial:\(assetID.uppercased())|0"
        }
        return Set(lines).sorted().joined(separator: "\n")
    }

    /// The present setting with every desktop choice replaced by the given video wallpaper.
    private static func storeData(selecting assetID: String) throws -> Data {
        let root = try PropertyListSerialization.propertyList(from: Data(contentsOf: store), format: nil)
        let config = try PropertyListSerialization.data(fromPropertyList: ["assetID": assetID], format: .binary, options: 0)
        func walk(_ x: Any) -> Any {
            guard var d = x as? [String: Any] else { return x }
            for (k, v) in d {
                if k == "Desktop", var desktop = v as? [String: Any], var content = desktop["Content"] as? [String: Any] {
                    content["Choices"] = [["Provider": aerialProvider, "Files": [Any](), "Configuration": config] as [String: Any]]
                    desktop["Content"] = content
                    desktop["LastSet"] = Date()
                    d[k] = desktop
                } else if k != "Idle" {
                    d[k] = walk(v)
                }
            }
            return d
        }
        return try PropertyListSerialization.data(fromPropertyList: walk(root), format: .binary, options: 0)
    }
    static func savedKey() -> String? { choiceKey(of: savedSlotState) }

    /// Remembers the present setting as "the video slot is selected".
    static func captureSlotState() {
        try? FileManager.default.removeItem(at: savedSlotState)
        try? FileManager.default.copyItem(at: store, to: savedSlotState)
    }

    /// What the user picked in System Settings: a still picture WallX can read, a still picture whose file has gone
    /// (macOS keeps showing its own cached copy), or something else (a video or dynamic wallpaper, or the default).
    enum Picked { case picture(URL), missing(URL), other }

    static func picked() -> Picked {
        if let key = currentKey(), key.lowercased().contains("aerial") { return .other }
        guard let screen = NSScreen.main ?? NSScreen.screens.first, let u = NSWorkspace.shared.desktopImageURL(for: screen),
              u.isFileURL, u.lastPathComponent != "DefaultDesktop.heic",
              ["heic", "heif", "jpg", "jpeg", "png", "tiff", "tif", "gif", "bmp", "webp"].contains(u.pathExtension.lowercased()) else { return .other }
        return FileManager.default.fileExists(atPath: u.path) ? .picture(u) : .missing(u)
    }

    /// macOS keeps its own copy of every picture added as a wallpaper, and goes on showing it after the original file
    /// has been deleted. Its wallpaper picker lists where that copy is, but macOS only lets an app read it when the
    /// user has given that app Full Disk Access, which WallX never asks for. So this normally returns nil; with that
    /// access it returns a copy in WallX's own folder.
    static func recoverCopy(ofMissing original: URL) -> URL? {
        let fm = FileManager.default
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 else { return nil }
        let list = URL(fileURLWithPath: String(cString: buffer))
            .appendingPathComponent("com.apple.wallpaper.agent/com.apple.wallpaper.view-model-cache/extension-com.apple.wallpaper.extension.image-desktop")
        guard let data = try? Data(contentsOf: list), let root = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return nil }
        func firstFileURL(_ x: Any) -> URL? {
            if let s = x as? String, s.hasPrefix("file://"), let u = URL(string: s) { return u }
            if let d = x as? [String: Any] { for v in d.values { if let u = firstFileURL(v) { return u } } }
            if let a = x as? [Any] { for v in a { if let u = firstFileURL(v) { return u } } }
            return nil
        }
        func find(_ x: Any) -> URL? {
            if let d = x as? [String: Any] {
                if let id = (d["id"] as? [String: Any])?["id"] as? String, id == original.path, let t = d["thumbnail"], let u = firstFileURL(t) { return u }
                for v in d.values { if let u = find(v) { return u } }
            } else if let a = x as? [Any] {
                for v in a { if let u = find(v) { return u } }
            } else if let inner = x as? Data, let p = try? PropertyListSerialization.propertyList(from: inner, format: nil) {
                return find(p)
            }
            return nil
        }
        guard let cached = find(root), cached.path != original.path,
              let source = CGImageSourceCreateWithURL(cached as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, width >= 1200 else { return nil }      // a small thumbnail would look blurred on the desktop
        let pictures = Aerials.support.appendingPathComponent("Pictures")
        try? fm.createDirectory(at: pictures, withIntermediateDirectories: true)
        let dest = pictures.appendingPathComponent(original.deletingPathExtension().lastPathComponent).appendingPathExtension(cached.pathExtension.isEmpty ? "jpg" : cached.pathExtension)
        try? fm.removeItem(at: dest)
        guard (try? fm.copyItem(at: cached, to: dest)) != nil else { return nil }
        return dest
    }

    /// The still picture the desktop shows now, if the user picked one and its file can be read.
    static func pickedPicture() -> URL? {
        if case .picture(let u) = picked() { return u }
        return nil
    }

    /// Makes the video slot the system wallpaper: the setting remembered from when the user chose it, or, on a Mac
    /// where that never happened, one written here. What was showing before is kept for `restorePrevious`.
    static func selectSlot(_ assetID: String) throws {
        let fm = FileManager.default
        // Moving from one video slot to another must not replace the picture the Mac had before WallX with a slot.
        let current = currentKey() ?? ""
        let showsVideo = current.contains(aerialProvider) || current.contains("|default|")
        if !(showsVideo && fm.fileExists(atPath: previousState.path)) {
            try? fm.removeItem(at: previousState)
            try? fm.copyItem(at: store, to: previousState)
        }
        let data = try (try? Data(contentsOf: savedSlotState)) ?? storeData(selecting: assetID)
        try write(data)
    }

    /// Puts back the wallpaper the Mac showed before WallX selected the video slot. False when there is none saved.
    @discardableResult static func restorePrevious() -> Bool {
        guard let data = try? Data(contentsOf: previousState) else { return false }
        try? FileManager.default.removeItem(at: previousState)
        return (try? write(data)) != nil
    }

    /// The wallpaper service only reads the setting when it starts, and would overwrite the file with its own copy
    /// if asked to quit politely, so it is ended outright; launchd starts it again at once.
    private static func write(_ data: Data) throws {
        try data.write(to: store, options: .atomic)
        for args in [["-9", "WallpaperAgent"], ["WallpaperAerialsExtension"]] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
        }
    }
}
