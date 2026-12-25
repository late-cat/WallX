// The lock screen side: macOS plays its "aerial" video wallpapers on the lock screen. WallX puts the user's converted
// video in the place of one downloaded aerial (the slot), after backing up Apple's file, and can put it back.
import Foundation

struct AerialSlot: Identifiable, Hashable {
    let id: String        // the asset ID, which is the file name
    let name: String      // e.g. "Golden Gate Sunset"
    let url: URL
}

enum Aerials {
    static let marker = "com.wallx.installed"
    static let keptAttributes = ["LastETag", "SourceURL", "com.apple.quarantine"]

    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.wallpaper/aerials")
    }
    static var support: URL {
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/WallX")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var backups: URL {
        let u = support.appendingPathComponent("Backups")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// The aerial videos macOS has downloaded, with their names from Apple's manifest.
    static func downloadedSlots() -> [AerialSlot] {
        var names: [String: String] = [:]
        if let data = try? Data(contentsOf: root.appendingPathComponent("manifest/entries.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let assets = json["assets"] as? [[String: Any]] {
            for a in assets { if let id = a["id"] as? String, let n = a["accessibilityLabel"] as? String { names[id.uppercased()] = n } }
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("videos"), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "mov" }.map { f in
            let id = f.deletingPathExtension().lastPathComponent
            return AerialSlot(id: id, name: names[id.uppercased()] ?? "Aerial \(id.prefix(6))", url: f)
        }.sorted { $0.name < $1.name }
    }

    static func isOurs(_ slot: AerialSlot) -> Bool { xattr(slot.url, marker) != nil }
    static func backupURL(_ slot: AerialSlot) -> URL { backups.appendingPathComponent("\(slot.id).mov") }
    static func hasBackup(_ slot: AerialSlot) -> Bool { FileManager.default.fileExists(atPath: backupURL(slot).path) }

    /// Copies Apple's file aside, unless the slot already holds our video. Refreshes the copy when Apple has updated the file.
    @discardableResult static func ensureBackup(_ slot: AerialSlot) throws -> URL {
        let fm = FileManager.default, b = backupURL(slot)
        if isOurs(slot) {
            guard fm.fileExists(atPath: b.path) else { throw WallError("The backup of Apple's \(slot.name) video is missing. Download it again in System Settings → Wallpaper.") }
            return b
        }
        let live = try fm.attributesOfItem(atPath: slot.url.path)
        if let old = try? fm.attributesOfItem(atPath: b.path), (old[.size] as? Int) == (live[.size] as? Int), (old[.modificationDate] as? Date) == (live[.modificationDate] as? Date) { return b }
        try? fm.removeItem(at: b)
        try fm.copyItem(at: slot.url, to: b)
        for name in keptAttributes { if let d = xattr(slot.url, name) { setXattr(b, name, d) } }
        return b
    }

    /// Puts `video` in the slot. The file keeps Apple's size, date and download tags, and replaces the old one in a single step.
    static func install(video: URL, into slot: AerialSlot) throws {
        let fm = FileManager.default
        let backup = try ensureBackup(slot)
        let attrs = try fm.attributesOfItem(atPath: backup.path)
        let target = (attrs[.size] as? Int) ?? 0
        let tmp = support.appendingPathComponent("install.tmp.mov")
        try? fm.removeItem(at: tmp)
        try fm.copyItem(at: video, to: tmp)
        let size = ((try fm.attributesOfItem(atPath: tmp.path))[.size] as? Int) ?? 0
        let pad = target - size
        if pad >= 8, pad < Int(UInt32.max) {     // a "free" box of zeros brings the file to exactly Apple's size
            let h = try FileHandle(forWritingTo: tmp)
            try h.seekToEnd()
            var header = Data()
            withUnsafeBytes(of: UInt32(pad).bigEndian) { header.append(contentsOf: $0) }
            header.append("free".data(using: .ascii)!)
            try h.write(contentsOf: header)
            try h.truncate(atOffset: UInt64(target))
            try h.close()
        }
        for name in keptAttributes { if let d = xattr(backup, name) { setXattr(tmp, name, d) } }
        setXattr(tmp, marker, Data("1".utf8))
        var set: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        if let m = attrs[.modificationDate] { set[.modificationDate] = m }
        try fm.setAttributes(set, ofItemAtPath: tmp.path)
        if rename(tmp.path, slot.url.path) != 0 { throw WallError("Couldn't replace the wallpaper video (\(String(cString: strerror(errno)))).") }
    }

    /// Puts Apple's own video back.
    static func restore(_ slot: AerialSlot) throws {
        let fm = FileManager.default, backup = backupURL(slot)
        guard fm.fileExists(atPath: backup.path) else { throw WallError("No backup of \(slot.name) was found.") }
        let tmp = support.appendingPathComponent("restore.tmp.mov")
        try? fm.removeItem(at: tmp)
        try fm.copyItem(at: backup, to: tmp)
        for name in keptAttributes { if let d = xattr(backup, name) { setXattr(tmp, name, d) } }
        removexattr(tmp.path, marker, 0)
        let attrs = try fm.attributesOfItem(atPath: backup.path)
        var set: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        if let m = attrs[.modificationDate] { set[.modificationDate] = m }
        try fm.setAttributes(set, ofItemAtPath: tmp.path)
        if rename(tmp.path, slot.url.path) != 0 { throw WallError("Couldn't restore the wallpaper video (\(String(cString: strerror(errno)))).") }
    }

    /// macOS only opens the new file after its wallpaper processes restart. Both must be ended: with only the aerial
    /// helper ended, the wallpaper stays black. launchd starts them again within a second.
    static func reloadSystemWallpaper() {
        for name in ["WallpaperAerialsExtension", "WallpaperAgent"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = [name]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            usleep(300_000)
        }
    }

    // MARK: extended attributes
    static func xattr(_ url: URL, _ name: String) -> Data? {
        let n = getxattr(url.path, name, nil, 0, 0, 0)
        guard n >= 0 else { return nil }
        var d = Data(count: n)
        let r = d.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, n, 0, 0) }
        return r >= 0 ? d : nil
    }
    static func setXattr(_ url: URL, _ name: String, _ data: Data) {
        _ = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, data.count, 0, 0) }
    }
}
