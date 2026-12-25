// What macOS itself is set to show. The lock screen video only plays while the system wallpaper is the video slot, so
// WallX remembers that setting and can put it back after the user picks a still wallpaper in System Settings.
import AppKit

enum SystemWallpaper {
    static var store: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    }
    static var savedSlotState: URL { Aerials.support.appendingPathComponent("slot-state.plist") }

    static func modified() -> Date? { (try? FileManager.default.attributesOfItem(atPath: store.path))?[.modificationDate] as? Date }

    /// A string naming what the desktop is set to show, without the timestamps macOS keeps rewriting.
    static func choiceKey(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), let root = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return nil }
        var parts: [String] = []
        func walk(_ x: Any, _ path: String) {
            guard let d = x as? [String: Any] else { return }
            if let desktop = d["Desktop"] as? [String: Any], let content = desktop["Content"] as? [String: Any], let choices = content["Choices"] as? [[String: Any]] {
                for c in choices {
                    let config = (c["Configuration"] as? Data)?.base64EncodedString() ?? ""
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
    static func savedKey() -> String? { choiceKey(of: savedSlotState) }

    /// Remembers the present setting as "the video slot is selected".
    static func captureSlotState() {
        try? FileManager.default.removeItem(at: savedSlotState)
        try? FileManager.default.copyItem(at: store, to: savedSlotState)
    }

    /// The still picture the desktop shows now, if the user picked one (not a video wallpaper, not the default).
    static func pickedPicture() -> URL? {
        if let key = currentKey(), key.lowercased().contains("aerial") { return nil }
        guard let screen = NSScreen.main ?? NSScreen.screens.first, let u = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        guard u.isFileURL, FileManager.default.fileExists(atPath: u.path), u.lastPathComponent != "DefaultDesktop.heic",
              ["heic", "heif", "jpg", "jpeg", "png", "tiff", "tif", "gif", "bmp", "webp"].contains(u.pathExtension.lowercased()) else { return nil }
        return u
    }

    /// Puts the remembered setting back. The wallpaper service only reads it when it starts, and would overwrite the
    /// file with its own copy if asked to quit politely, so it is ended outright; launchd starts it again at once.
    static func restoreSlotState() throws {
        let data = try Data(contentsOf: savedSlotState)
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
