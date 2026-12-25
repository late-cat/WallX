<div align="center">

<img src="Resources/AppIcon-1024.png" width="148" alt="WallX icon">

# WallX

### Any video as a live wallpaper on your Mac.<br>On the lock screen too.

<a href="https://github.com/late-cat/WallX/releases/latest/download/WallX.zip"><img src="https://img.shields.io/badge/Download_for_Mac-WallX_0.1-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download WallX for Mac" height="44"></a>

[Download](https://github.com/late-cat/WallX/releases/latest/download/WallX.zip) · [Get started](#get-started) · [Modes](#three-modes) · [Library](#library) · [Settings](#settings) · [How it works](#how-it-works) · [Help](#help)

<br>

<img src="docs/demo.gif" width="760" alt="The same video playing on the lock screen and then on the desktop">

<sub>An illustration made from the demo video: your video on the lock screen, then on the desktop.</sub>

</div>

<br>

macOS only plays its own video wallpapers on the lock screen. WallX gets **your** video there, plays it behind your desktop icons, and hands over between the two when you unlock.

<table>
<tr>
<td width="33%" valign="top">

### 🔒 Lock screen
Your video plays on the lock screen, in the place of one of Apple's video wallpapers.

</td>
<td width="33%" valign="top">

### 🖥️ Desktop
The same video loops behind your icons, without a seam, and pauses when you can't see it.

</td>
<td width="33%" valign="top">

### 🎞️ Library
Add as many videos as you like. Each is converted once and kept, so switching is instant.

</td>
</tr>
<tr>
<td valign="top">

### 🎛️ Three modes
Both screens, lock screen only, or desktop only, with any picture on the other one.

</td>
<td valign="top">

### 🔋 Light on power
Hardware decoding, and the desktop video stops whenever it is hidden.

</td>
<td valign="top">

### ↩️ One switch to undo
Off puts Apple's wallpaper back and leaves your Mac as it was.

</td>
</tr>
</table>

## Get started

> [!NOTE]
> WallX needs **macOS 27** on an **Apple silicon** Mac. That is the only setup it has been tested on.

**Install it**

1. [Download `WallX.zip`](https://github.com/late-cat/WallX/releases/latest/download/WallX.zip), and unzip it.
2. Open **WallX**. The first time, macOS shows **“WallX” Not Opened**: *“Apple could not verify “WallX” is free of malware that may harm your Mac or compromise your privacy.”* Click **Done**, not Move to Bin.
3. Open **System Settings → Privacy & Security** and scroll down to **Security**. Next to *“WallX” was blocked to protect your Mac*, click **Open Anyway**, then **Open Anyway** again, and confirm with Touch ID or your password.
4. WallX opens and offers to move itself to your Applications folder. Click **Move to Applications**.

> [!IMPORTANT]
> That warning appears because WallX is not signed with a paid Apple developer certificate, not because something is wrong with it. You only do this once. The code is all in this repository, and you can [build it yourself](#build-it-yourself) to avoid the warning.

**Set your wallpaper**

5. Click **Add Video…**, or drop a video on the window. MP4 and MOV work as they are.
6. Choose where it plays: **Lock Screen & Desktop**, **Lock Screen** or **Desktop**. The desktop changes at once; for the lock screen, WallX converts the video once (about a minute for a short clip) and switches your Mac to it.

Lock your Mac with <kbd>Control</kbd> <kbd>Command</kbd> <kbd>Q</kbd> to see it.

> [!TIP]
> **Need a video to try?** Here is the [F1 demo clip](https://drive.google.com/file/d/1lkoq1xW8YVgNMS5TR-jv6lyhDvwgKVWR/view?usp=drive_link) used in the pictures on this page (4K, 26 seconds). It is a WebM file, so it needs ffmpeg ([see below](#good-to-know)).

> [!TIP]
> Never downloaded one of Apple's video wallpapers? In Wallpaper settings, click any of them once so macOS downloads it. WallX needs one to take the place of.

<a name="build-it-yourself"></a>
<details>
<summary><b>Prefer to build it yourself?</b> (no warning from macOS)</summary>

<br>

```bash
git clone https://github.com/late-cat/WallX.git
cd WallX
./build.sh
open build/WallX.app
```

Building needs only Apple's Command Line Tools (`xcode-select --install`), not Xcode.

</details>

**A quick look around the app:**

<div align="center">
<img src="docs/tour.gif" width="820" alt="A tour of WallX: the three modes, the library and the settings">
<br>
<sub>The three modes, then the library and the settings.</sub>
</div>

## Three modes

The two previews at the top of the window always show what each screen will display, marked **Live** for video and **Still** for a picture.

<table>
<tr>
<th width="33%">Lock Screen & Desktop</th>
<th width="33%">Lock Screen</th>
<th width="33%">Desktop</th>
</tr>
<tr>
<td><img src="docs/wallpaper.png" alt="Both screens live"></td>
<td><img src="docs/lock-screen-mode.png" alt="Lock Screen mode"></td>
<td><img src="docs/desktop-mode.png" alt="Desktop mode"></td>
</tr>
<tr>
<td valign="top">The video is live on both. On unlock, the desktop carries on from the moment the lock screen reached.</td>
<td valign="top">The video plays on the lock screen. The desktop shows any picture you choose.</td>
<td valign="top">The video plays on the desktop. The lock screen shows any wallpaper you choose.</td>
</tr>
</table>

**Choosing the other screen's picture.** Click a thumbnail, use **Choose a Picture…**, or use **Pick in Wallpaper Settings…** and pick any still wallpaper in Apple's own picker. In Lock Screen mode WallX moves that picture to the desktop and switches the system back to your video, so you keep both.

**Fit to screen.** **Fill** covers the screen and crops what doesn't fit, **Fit** shows the whole video with bars, **Stretch** fills without cropping. The desktop changes at once; the lock screen converts once more the first time a video is used with a new fit.

## Library

<img src="docs/library.png" alt="The library, with storage for each video">

Click a video to use it. Right-click it to remove it. The **Storage** section shows what everything takes on disk, video by video:

- **✕ on a chip** removes one converted copy (about 550 MB each, one per fit used).
- **The trash button** removes a video and its copies. WallX asks first, and never touches the file you added it from.
- **Remove All Converted Copies** keeps the videos. A removed copy is made again when it is next needed.

<details>
<summary><b>What converting looks like</b></summary>

<br>

<img src="docs/converting.png" alt="A video being converted for the lock screen">

The first time a video goes on the lock screen, WallX converts it and shows the progress. The copy is kept, so switching back to that video later is instant.

</details>

## Settings

<img src="docs/settings.png" alt="Settings">

| Setting | What it does | Default |
| --- | --- | :-: |
| **Open WallX at login** | Starts WallX with your Mac, so the desktop video is there after a restart. The lock screen video works even when WallX is not running. | Off |
| **Pause on battery** | The desktop shows a still frame while the Mac is unplugged. | Off |
| **Pause in Low Power Mode** | The same, whenever Low Power Mode is on. | On |
| **Keep the display on after locking** | macOS turns the display off about 5 seconds after you lock. This keeps it on for 15 seconds to 2 minutes so the video can be seen. Longer uses more battery. | 30 s |
| **Video wallpaper to replace** | Which of Apple's video wallpapers gives up its place to your video. Apple's original is kept and comes back when you turn WallX off. | First found |
| **Turn Live Wallpaper Off** | Goes back to the Mac's own wallpaper on both screens. | |

The desktop video also pauses by itself whenever you can't see it: when windows cover the desktop, when the display sleeps, and while the Mac is locked.

WallX lives in the menu bar. Closing the window does not quit it.

## How it works

<div align="center">
<img src="docs/how-it-works.svg" width="900" alt="How WallX works: your video is converted once and put in the place of one of Apple's video wallpapers, which the lock screen plays. The same video plays in WallX's own window on the desktop, and the two hand over on unlock.">
</div>

<table>
<tr>
<td width="33%" valign="top">

**On the desktop**

A borderless window sits just above the system wallpaper and below your icons, on every display, and loops the video with hardware decoding.

</td>
<td width="33%" valign="top">

**On the lock screen**

WallX converts your video to the exact format of Apple's video wallpapers and puts it in the place of one of them, after backing up Apple's file.

</td>
<td width="33%" valign="top">

**Between the two**

For the first 45 seconds of a lock, the desktop video runs unseen in step with the lock screen, so on unlock it only has to fade in.

</td>
</tr>
</table>

<details>
<summary><b>Why renaming a video into Apple's folder doesn't work</b></summary>

<br>

macOS keeps its downloaded video wallpapers in `~/Library/Application Support/com.apple.wallpaper/aerials/videos/`. A video simply renamed into that folder plays once, then freezes or goes black.

The reason is how the system's wallpaper player works. Apple's files are 240 fps HEVC with *temporal levels*. The player shows only the lower levels during normal playback, then steps up through the higher ones to slow the video to a stop when you unlock. A file without that level information fails at that step (`VideoSampleReadingErrors`, code 4: `noTemporalInfo`), and the player stays dead.

So WallX converts each video to what the player expects:

- HEVC Main 10, 3840×2160, 240 fps, encoded with the Mac's hardware encoder (VideoToolbox) with temporal layers;
- sample-level temporal information relabelled into the five levels Apple's files use, with the 60 fps frames in the levels the player shows;
- the clip repeated to about five minutes, because the player hiccups each time a file ends;
- the same size, date and download tags as Apple's file, swapped in as a single step.

To stay in step on unlock, WallX reads from the system log where the lock screen video started.

</details>

## Good to know

- **Unofficial.** WallX relies on how macOS 27 stores and plays its wallpapers. An update can change that; the desktop video would keep working, the lock screen video might not until WallX is updated.
- **It goes by an Apple name in System Settings.** Your video takes the place of one of Apple's video wallpapers, so System Settings → Wallpaper shows that one, for example "Golden Gate Sunset", as selected. WallX selects it for you; leave it selected.
- **Locking shows a small change of picture.** macOS always resumes the lock screen video from where it last stopped.
- **WebM and MKV** need [ffmpeg](https://ffmpeg.org) (`brew install ffmpeg`). WallX then converts them itself.
- **Older macOS.** The desktop video should work on macOS 15 and later. The lock screen video is not supported there, because those versions keep Apple's video wallpapers in a different place.

## Help

<details>
<summary><b>Permissions and what WallX touches</b></summary>

<br>

WallX asks for no special permissions: no Accessibility, no Screen Recording, no Full Disk Access. What macOS may show you:

| When | What macOS shows | What to do |
| --- | --- | --- |
| First launch | **“WallX” Not Opened**: Apple could not verify it is free of malware | Click **Done**, then **System Settings → Privacy & Security → Open Anyway** |
| You turn on **Open WallX at login** | A notice that WallX was added as a login item | Nothing; you can undo it in the same setting |
| You pick a file from Desktop, Documents or Downloads | Possibly a request to let WallX access that folder | **Allow**. WallX copies the video or picture into its own folder and does not need the original again |

What WallX reads and changes on your Mac:

- its own folder, `~/Library/Application Support/WallX` (your library, chosen pictures, and the backup of Apple's video);
- one video file in `~/Library/Application Support/com.apple.wallpaper/aerials/videos/`, which it replaces and can restore;
- the system wallpaper setting, when it switches the system back to the video wallpaper or sets a lock screen picture you chose;
- the system's wallpaper service, which it restarts so macOS loads the new file (the desktop flickers once);
- the wallpaper service's log, to follow where the lock screen video is.

It sends nothing over the network.

</details>

<details>
<summary><b>Troubleshooting</b></summary>

<br>

| What you see | What to do |
| --- | --- |
| The lock screen shows a still picture or Apple's own video | Another wallpaper was chosen in System Settings. Open WallX and click **Use My Video Again** on the warning. |
| The lock screen is black or frozen | Turn Live wallpaper off and on again. This reinstalls the video and restarts the system's wallpaper service. |
| "macOS can't read this video format" | The file is WebM or MKV and ffmpeg is not installed. Install ffmpeg, or use an MP4 or MOV. |
| The Dock shows a blank icon | macOS caches icons; quit and reopen WallX. |

</details>

<details>
<summary><b>Turning it off and uninstalling</b></summary>

<br>

- **Off:** use the Live wallpaper switch at the bottom of the sidebar, or in the menu bar. Apple's video goes back in its place, your Mac returns to the wallpaper it had before, the desktop video stops, and nothing keeps running. Your library is kept.
- **Quit:** press <kbd>Command</kbd> <kbd>Q</kbd> with the WallX window open, or use **Quit WallX** in the menu bar icon or in Settings. With its window closed WallX lives only in the menu bar, so it is not in the Dock or the Force Quit list; opening the app again brings the window back.
- **Uninstall:** in Settings, click **Uninstall…**. WallX puts your Mac back as it was, deletes its library and settings (`~/Library/Application Support/WallX`), and moves itself to the Bin.

</details>

---

<div align="center">

Made by **Bapi Mondal** ([late-cat](https://github.com/late-cat)) · MIT licence · [LICENSE](LICENSE)

<sub>WallX is a personal project and is not affiliated with Apple.</sub>

</div>
