// The window: a sidebar with four pages. Wallpaper shows what each screen displays and lets you change it, Library
// holds the videos, Settings and About hold the rest. Everything resizes with the window.
import SwiftUI
import UniformTypeIdentifiers

// MARK: building blocks

/// The sidebar's translucent background.
struct SidebarBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// A page: large title, optional button on the right, scrolling content kept to a comfortable width.
struct PageScaffold<Trailing: View, Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(size: 28, weight: .bold))
                        Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    trailing()
                }
                content()
            }
            .padding(.horizontal, 30).padding(.top, 40).padding(.bottom, 28)
            .frame(maxWidth: 940, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

/// A titled group box.
struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty { Text(title).font(.headline) }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// A picture that fills, fits or stretches inside whatever space it is given.
struct FittedImage: View {
    let image: NSImage
    let fit: Fit
    var body: some View {
        GeometryReader { g in
            Group {
                switch fit {
                case .fill: Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                case .fit: Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                case .stretch: Image(nsImage: image).resizable()
                }
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
        }
    }
}

/// A small picture of a screen: the lock screen with its clock, or the desktop with its Dock.
struct ScreenPreview: View {
    let title: String
    let image: NSImage?
    let live: Bool
    let caption: String
    let isLock: Bool
    let fit: Fit
    let aspect: Double
    let emptyText: String
    let busy: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Color.black.aspectRatio(aspect, contentMode: .fit)
                .overlay { picture }
                .overlay { GeometryReader { g in furniture(g.size) } }
                .overlay(alignment: .topLeading) { if image != nil { badge.padding(10) } }
                .overlay { if let busy { ZStack { Color.black.opacity(0.6); VStack(spacing: 8) { ProgressView().controlSize(.small); Text(busy).font(.callout).foregroundStyle(.white) } } } }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.14)))
                .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            Text(caption).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @ViewBuilder private var picture: some View {
        if let image { FittedImage(image: image, fit: fit) } else {
            ZStack {
                LinearGradient(colors: [Color(white: 0.30), Color(white: 0.16)], startPoint: .top, endPoint: .bottom)
                VStack(spacing: 6) { Image(systemName: "macwindow").font(.system(size: 26)); Text(emptyText).font(.callout) }
                    .foregroundStyle(.white.opacity(0.7)).padding(.top, isLock ? 40 : 0)
            }
        }
    }

    @ViewBuilder private func furniture(_ size: CGSize) -> some View {
        if isLock {       // a clock, as on the real lock screen
            VStack(spacing: 0) {
                Text("Fri 25 Dec").font(.system(size: max(7, size.height * 0.045), weight: .medium))
                Text("9:41").font(.system(size: max(18, size.height * 0.17), weight: .semibold, design: .rounded))
                Spacer()
            }
            .frame(maxWidth: .infinity).padding(.top, size.height * 0.07)
            .foregroundStyle(.white.opacity(0.92)).shadow(color: .black.opacity(0.35), radius: 3)
        } else {          // a Dock, as on the desktop
            VStack {
                Spacer()
                let d = max(7, size.height * 0.055)
                HStack(spacing: d * 0.4) { ForEach(0..<7, id: \.self) { _ in RoundedRectangle(cornerRadius: d * 0.25).fill(.white.opacity(0.75)).frame(width: d, height: d) } }
                    .padding(.horizontal, d * 0.6).padding(.vertical, d * 0.4)
                    .background(RoundedRectangle(cornerRadius: d * 0.6).fill(.white.opacity(0.22)))
                    .padding(.bottom, size.height * 0.045)
            }.frame(maxWidth: .infinity)
        }
    }

    private var badge: some View {
        HStack(spacing: 4) {
            if live { Circle().fill(Color.red).frame(width: 6, height: 6) }
            Text(live ? "Live" : "Still").font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 3.5)
        .background(Capsule().fill(.black.opacity(0.55))).foregroundStyle(.white)
    }
}

/// A row of small thumbnails to choose from.
struct ThumbStrip: View {
    let items: [GalleryItem]
    let selected: URL?
    let pick: (GalleryItem) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(items) { item in
                    let isSelected = item.url?.path == selected?.path
                    Button { pick(item) } label: {
                        VStack(spacing: 5) {
                            Color.black.frame(width: 112, height: 72)
                                .overlay { if let t = item.thumb { FittedImage(image: t, fit: .fill) } }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: isSelected ? 3 : 1))
                            Text(item.title).font(.caption).lineLimit(1).frame(width: 112).foregroundStyle(isSelected ? .primary : .secondary)
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(.vertical, 2)
        }
    }
}

/// One line of a settings group: what it is, a sentence about it, and the control.
struct SettingRow<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var control: () -> Control
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            control()
        }
    }
}

enum Pickers {
    @MainActor static func video() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie] + [UTType(filenameExtension: "webm"), UTType(filenameExtension: "mkv")].compactMap { $0 }
        p.allowsMultipleSelection = false
        p.message = "Choose a video for your wallpaper"
        if p.runModal() == .OK, let u = p.url { AppModel.shared.importVideo(u) }
    }
    @MainActor static func picture(_ use: (URL) -> Void) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        p.message = "Choose a picture"
        if p.runModal() == .OK, let u = p.url { use(u) }
    }
}

// MARK: the window

struct MainView: View {
    @ObservedObject var m = AppModel.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 212)
            Divider()
            page.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 840, minHeight: 560)
        .ignoresSafeArea()
        .overlay { if m.dropTargeted { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 4).padding(4) } }
        .onDrop(of: [.fileURL], isTargeted: $m.dropTargeted) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in AppModel.shared.importVideo(url) } } }
            return true
        }
    }

    @ViewBuilder private var page: some View {
        switch m.page {
        case .wallpaper: WallpaperPage()
        case .library: LibraryPage()
        case .settings: SettingsPage()
        case .about: AboutPage()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            Color.clear.frame(height: 44)       // room for the window's close, minimise and zoom buttons
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 34, height: 34)
                Text("WallX").font(.title3.weight(.bold))
            }.padding(.horizontal, 12).padding(.bottom, 12)
            ForEach(Page.allCases) { p in
                let selected = m.page == p
                Button { m.page = p } label: {
                    HStack(spacing: 9) {
                        Image(systemName: p.icon).frame(width: 20).foregroundStyle(selected ? Color.accentColor : .secondary)
                        Text(p.title)
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.primary.opacity(0.10) : .clear))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.horizontal, 8)
            }
            Spacer()
            Divider().padding(.horizontal, 12)
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Live wallpaper").font(.callout.weight(.medium))
                    Text(m.enabled ? (m.mode == .both ? "On · both screens" : (m.mode == .lock ? "On · lock screen" : "On · desktop")) : "Off").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Toggle("", isOn: $m.enabled).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(SidebarBackground())
    }
}

// MARK: Wallpaper

struct WallpaperPage: View {
    @ObservedObject var m = AppModel.shared

    var body: some View {
        PageScaffold(title: "Wallpaper", subtitle: "What your lock screen and desktop show.", trailing: { EmptyView() }) {
            previews
            if !m.enabled { off }
            else if m.videos.isEmpty { empty }
            else {
                Picker("", selection: $m.mode) { ForEach(Mode.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.large).frame(maxWidth: .infinity)
                video
                if m.isLockOnly { desktopPicture }
                if m.isDesktopOnly { lockPicture }
                if m.usesLock { lockStatus }
            }
            if let e = m.errorText { errorRow(e) }
        }
    }

    private var previews: some View {
        HStack(alignment: .top, spacing: 20) {
            ScreenPreview(title: "Lock Screen", image: m.usesLock ? m.thumbnail : (m.enabled ? lockThumb : nil), live: m.usesLock && m.thumbnail != nil,
                          caption: lockCaption, isLock: true, fit: m.fit, aspect: m.screenAspect, emptyText: "macOS wallpaper", busy: m.busyText)
            ScreenPreview(title: "Desktop", image: m.enabled ? desktopThumb : nil, live: m.usesDesktopVideo && m.thumbnail != nil,
                          caption: desktopCaption, isLock: false, fit: m.fit, aspect: m.screenAspect, emptyText: "macOS wallpaper", busy: nil)
        }
    }

    private var lockThumb: NSImage? { m.lockPicture.flatMap { u in m.gallery.first { $0.url?.path == u.path }?.thumb } }
    private var desktopThumb: NSImage? {
        if m.usesDesktopVideo { return m.thumbnail }
        if let u = m.desktopImage { return m.gallery.first { $0.url?.path == u.path }?.thumb ?? m.thumbnail }
        return m.thumbnail
    }
    private var lockCaption: String {
        if !m.enabled || m.thumbnail == nil { return "Your macOS wallpaper" }
        if m.usesLock { return "Your video, live" }
        return m.lockPicture.map { "Picture: " + $0.deletingPathExtension().lastPathComponent } ?? "Your macOS wallpaper"
    }
    private var desktopCaption: String {
        if !m.enabled || m.thumbnail == nil { return "Your macOS wallpaper" }
        if m.usesDesktopVideo { return "Your video, live" }
        return m.desktopImage.map { "Picture: " + $0.deletingPathExtension().lastPathComponent } ?? "Still frame of the video"
    }

    private var off: some View {
        Card(title: "") {
            HStack(spacing: 14) {
                Image(systemName: "moon.zzz.fill").font(.title).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Live wallpaper is off").font(.headline)
                    Text("Your Mac shows its own wallpaper on the lock screen and the desktop, exactly as before. Your videos stay in the library, so switching back on is instant.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Turn On") { m.enabled = true }.controlSize(.large)
            }
        }
    }

    private var empty: some View {
        Card(title: "") {
            VStack(spacing: 10) {
                Image(systemName: "film.stack").font(.system(size: 34)).foregroundStyle(.secondary)
                Text("Add a video to begin").font(.headline)
                Text("Any MP4 or MOV works. Drop it on this window, or choose a file.").font(.callout).foregroundStyle(.secondary)
                Button("Add Video…") { Pickers.video() }.controlSize(.large).keyboardShortcut(.defaultAction)
            }.frame(maxWidth: .infinity).padding(.vertical, 14)
        }
    }

    private var video: some View {
        Card(title: "Video") {
            HStack(spacing: 14) {
                Color.black.frame(width: 128, height: 80)
                    .overlay { if let t = m.thumbnail { FittedImage(image: t, fit: .fill) } }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.videoName).font(.title3.weight(.semibold)).lineLimit(1)
                    Text(m.videos.count == 1 ? "1 video in your library" : "\(m.videos.count) videos in your library").font(.callout).foregroundStyle(.secondary)
                    Button("Change Video…") { m.page = .library }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text("Fit to screen").font(.callout).foregroundStyle(.secondary)
                    Picker("", selection: $m.fit) { ForEach(Fit.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 210)
                }
            }
        }
    }

    private var desktopPicture: some View {
        Card(title: "Desktop picture") {
            ThumbStrip(items: m.gallery, selected: m.desktopImage) { m.notice = nil; m.setDesktopImage($0.url) }
            HStack {
                Button("Pick in Wallpaper Settings…") { m.notice = nil; m.openWallpaperSettings() }
                Button("Choose a Picture…") { Pickers.picture { m.setDesktopImage($0) } }
                Spacer()
            }
            Text(m.notice ?? "A still wallpaper picked in System Settings moves to the desktop; the lock screen keeps your video.")
                .font(.callout).foregroundStyle(m.notice == nil ? .secondary : .primary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lockPicture: some View {
        Card(title: "Lock screen picture") {
            let pictures = m.gallery.filter { $0.url != nil }
            if !pictures.isEmpty { ThumbStrip(items: pictures, selected: m.lockPicture) { if let u = $0.url { m.setLockPicture(u) } } }
            HStack {
                Button("Pick in Wallpaper Settings…") { m.openWallpaperSettings() }
                Button("Choose a Picture…") { Pickers.picture { m.setLockPicture($0) } }
                Spacer()
            }
            Text("The lock screen shows your macOS wallpaper: choose a picture here, or anything you like in System Settings.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lockStatus: some View {
        let ok = m.lockReady && m.slotSelected != false
        return Card(title: "") {
            HStack(spacing: 10) {
                if m.progress != nil { ProgressView().controlSize(.small) }
                else { Image(systemName: ok ? "checkmark.circle.fill" : (m.lockReady ? "exclamationmark.triangle.fill" : "lock.circle")).font(.title3).foregroundStyle(ok ? .green : (m.lockReady ? .orange : .secondary)) }
                Text(m.lockReady && m.slotSelected == false ? "The lock screen video is paused." : m.lockStatus).font(.body.weight(.medium)).lineLimit(2)
                Spacer()
                if let p = m.progress { Text("\(Int(p * 100))%").font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
            }
            if let p = m.progress {
                ProgressView(value: p)
                Text("Each video is converted once for the lock screen, then kept.").font(.caption).foregroundStyle(.secondary)
            }
            if m.lockReady, m.slotSelected == false {
                HStack(alignment: .top) {
                    Text(m.pickProblem ?? "Another wallpaper was chosen in System Settings, so macOS is showing that on the lock screen.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Use My Video Again") { m.reselectSlot() }
                }
            } else if ok {
                Text("In System Settings it appears as “\(m.currentSlot?.name ?? "")”. WallX plays your video in that wallpaper’s place, so leave it selected there.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func errorRow(_ e: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(e).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Dismiss") { m.errorText = nil }.buttonStyle(.link)
        }
        .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Color.yellow.opacity(0.12)))
    }
}

// MARK: Library

struct LibraryPage: View {
    @ObservedObject var m = AppModel.shared

    var body: some View {
        PageScaffold(title: "Library", subtitle: "Your videos. Click one to use it; right-click to remove it.",
                     trailing: { Button { Pickers.video() } label: { Label("Add Video…", systemImage: "plus") }.controlSize(.large) }) {
            if let b = m.busyText { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(b).foregroundStyle(.secondary) } }
            if m.videos.isEmpty {
                Card(title: "") {
                    VStack(spacing: 10) {
                        Image(systemName: "film.stack").font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("No videos yet").font(.headline)
                        Text("Drop a video on this window, or use Add Video.").font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 20)
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: 18)], alignment: .leading, spacing: 20) {
                    ForEach(m.videos) { v in tile(v) }
                }
            }
            if !m.videos.isEmpty { storage }
            if let e = m.errorText {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(e).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") { m.errorText = nil }.buttonStyle(.link)
                }
            }
        }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    /// What each video takes on disk, with a way to remove any converted copy, any video, or all converted copies.
    private var storage: some View {
        Card(title: "Storage") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(m.libraryBytes.isEmpty ? "…" : m.libraryBytes) in total · \(size(m.convertedBytes)) of it converted copies")
                    Text("WallX converts a video once per fit for the lock screen and keeps the copy, so switching is instant. A removed copy is made again when it is next needed.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button("Remove All Converted Copies") { m.clearConverted() }.disabled(m.convertedBytes == 0)
            }
            ForEach(m.storage) { row in
                Divider()
                HStack(alignment: .center, spacing: 12) {
                    Color.black.frame(width: 64, height: 40)
                        .overlay { if let t = m.videos.first(where: { $0.id == row.id })?.thumb { FittedImage(image: t, fit: .fill) } }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.body.weight(.medium)).lineLimit(1)
                        Text("Original · \(size(row.originalBytes))").font(.caption).foregroundStyle(.secondary)
                    }.frame(minWidth: 120, alignment: .leading)
                    Spacer(minLength: 8)
                    if row.copies.isEmpty { Text("No converted copies").font(.caption).foregroundStyle(.secondary) }
                    ForEach(row.copies, id: \.fit) { copy in
                        HStack(spacing: 6) {
                            Text("\(copy.fit.title) · \(size(copy.bytes))").font(.callout)
                            Button { m.removeConverted(row.id, fit: copy.fit) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain).help("Remove the \(copy.fit.title) copy of \(row.name)")
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                    Button { m.confirmRemoveVideo(row.id) } label: { Image(systemName: "trash") }
                        .help("Remove \(row.name) from the library")
                }
            }
        }
    }

    private func tile(_ v: VideoItem) -> some View {
        let selected = v.id == m.currentVideo
        return Button { m.selectVideo(v.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.black.aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .overlay { if let t = v.thumb { FittedImage(image: t, fit: .fill) } }
                    .overlay(alignment: .topLeading) {
                        if selected {
                            Text("In use").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 3.5)
                                .background(Capsule().fill(Color.accentColor)).foregroundStyle(.white).padding(8)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: selected ? 3 : 1))
                Text(v.name).font(.headline).lineLimit(1)
                Text(m.summary(of: v.id)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Use This Video") { m.selectVideo(v.id) }
            Divider()
            Button("Remove from Library…") { m.confirmRemoveVideo(v.id) }
        }
    }
}

// MARK: Settings

struct SettingsPage: View {
    @ObservedObject var m = AppModel.shared

    var body: some View {
        PageScaffold(title: "Settings", subtitle: "How WallX behaves.", trailing: { EmptyView() }) {
            Card(title: "General") {
                SettingRow(title: "Open WallX at login", detail: "Keeps the desktop video and the lock screen in step after a restart.") {
                    Toggle("", isOn: Binding(get: { m.openAtLogin }, set: { m.setOpenAtLogin($0) })).toggleStyle(.switch).labelsHidden()
                }
                if let e = m.errorText {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(e).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Dismiss") { m.errorText = nil }.buttonStyle(.link)
                    }
                }
            }
            Card(title: "Desktop video") {
                SettingRow(title: "Pause on battery", detail: "The desktop shows a still frame while the Mac is unplugged.") {
                    Toggle("", isOn: $m.pauseOnBattery).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                SettingRow(title: "Pause in Low Power Mode", detail: "") {
                    Toggle("", isOn: $m.pauseLowPower).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                SettingRow(title: "Always paused when you can't see it", detail: "The video stops decoding when windows cover the desktop, when the display sleeps, and while the Mac is locked.") { EmptyView() }
            }
            Card(title: "Lock screen") {
                SettingRow(title: "Keep the display on after locking", detail: "macOS turns the display off about 5 seconds after you lock. A longer time lets the video be seen, and uses more battery.") {
                    Picker("", selection: $m.lockLitSeconds) {
                        Text("macOS default").tag(0)
                        Text("15 seconds").tag(15)
                        Text("30 seconds").tag(30)
                        Text("1 minute").tag(60)
                        Text("2 minutes").tag(120)
                    }.labelsHidden().frame(width: 150)
                }
                Divider()
                if m.slots.isEmpty {
                    SettingRow(title: "Video wallpaper to replace", detail: "No Apple video wallpaper is downloaded on this Mac yet. In Wallpaper Settings, click any video wallpaper once (Landscape, Cityscape, Underwater or Earth) so macOS downloads it; it then appears here.") {
                        Button("Wallpaper Settings…") { m.openWallpaperSettings() }
                    }
                } else if m.slots.count == 1 {
                    SettingRow(title: "Video wallpaper replaced: \(m.slots[0].name)", detail: "WallX puts your video in the place of one of Apple's video wallpapers and keeps the original safe. This is the only one downloaded on this Mac, so there is nothing to choose. To have a choice, click another video wallpaper once in Wallpaper Settings so macOS downloads it.") {
                        Button("Add Another…") { m.openWallpaperSettings() }
                    }
                } else {
                    SettingRow(title: "Video wallpaper to replace", detail: "WallX puts your video in the place of one of Apple's video wallpapers and keeps the original safe. These are the ones downloaded on this Mac.") {
                        Picker("", selection: Binding(get: { m.slotID ?? "" }, set: { m.slotID = $0 })) {
                            ForEach(m.slots) { Text($0.name).tag($0.id) }
                        }.labelsHidden().frame(width: 190)
                    }
                }
            }
            Card(title: "Turn off, quit or uninstall") {
                SettingRow(title: "Go back to the Mac's own wallpaper", detail: "Stops the desktop video and puts Apple's video and your previous wallpaper back. Your library is kept.") {
                    Button(m.enabled ? "Turn Live Wallpaper Off" : "Live Wallpaper Is Off") { m.enabled = false }.disabled(!m.enabled)
                }
                Divider()
                SettingRow(title: "Quit WallX", detail: "Closes the app, also from the menu bar. The desktop video stops; the lock screen keeps your video. Open WallX again to bring it back.") {
                    Button("Quit WallX") { NSApp.terminate(nil) }
                }
                Divider()
                SettingRow(title: "Uninstall WallX", detail: "Puts your Mac back as it was, deletes your library and settings, and moves WallX to the Bin.") {
                    Button("Uninstall…") { m.uninstall() }
                }
            }
        }
    }
}

// MARK: About

struct AboutPage: View {
    @ObservedObject var m = AppModel.shared

    var body: some View {
        PageScaffold(title: "About", subtitle: "WallX \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1") (build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–")) · Any video as a live wallpaper on your Mac.",
                     trailing: { Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 72, height: 72) }) {
            Card(title: "How it works") {
                point("display", "On the desktop", "WallX plays your video in its own window behind your icons, with hardware decoding. It loops without a seam and pauses whenever you can't see it.")
                point("lock", "On the lock screen", "macOS only plays its own video wallpapers there. WallX converts your video to that format once, puts it in the place of one Apple video, and keeps Apple's original so it can always be put back.")
                point("arrow.left.arrow.right", "Between the two", "When both are live, the desktop video picks up from the moment the lock screen reached.")
            }
            Card(title: "Good to know") {
                point("checkmark.shield", "Easy to undo", "Turning live wallpaper off restores Apple's video and removes the desktop window. Nothing else on the Mac is changed.")
                point("exclamationmark.triangle", "macOS updates", "The lock screen part relies on how macOS 27 plays its wallpapers. A future update could change that; the desktop part would keep working.")
                point("laptopcomputer", "Which Macs", "Built and tested on macOS 27 with Apple silicon. The desktop video needs macOS 15 or later. The lock screen video needs Apple's video wallpapers where macOS 27 keeps them; older versions keep them elsewhere and are not supported yet.")
                point("gearshape.2", "The system wallpaper", "For the lock screen video, the replaced video wallpaper stays selected in System Settings. WallX puts it back when you pick a still picture there.")
            }
        }
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).frame(width: 28).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
