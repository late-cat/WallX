# WallX

**Any video as a live wallpaper on your Mac, on the lock screen as well as the desktop.**

macOS only plays its own video wallpapers on the lock screen. WallX gets your video there too, plays it behind your desktop icons, and hands over between the two when you unlock.

![WallX showing the same video live on the lock screen and the desktop](docs/wallpaper.png)

## What it does

- **Lock screen video.** Your own video plays on the lock screen, in the place of one of Apple's video wallpapers.
- **Desktop video.** The same video loops behind your icons, with hardware decoding, and pauses whenever you can't see it.
- **Three modes.** Lock Screen & Desktop, Lock Screen only (with any picture on the desktop), or Desktop only (with any wallpaper on the lock screen).
- **A library.** Add several videos and switch between them. Each one is converted once and kept.
- **One switch to undo it all.** Turning live wallpaper off puts Apple's video back and leaves your Mac as it was.

## Requirements

- macOS 27 on an Apple silicon Mac. This is the only setup WallX has been tested on.
- MP4 or MOV videos. For WebM or MKV, install [ffmpeg](https://ffmpeg.org) (`brew install ffmpeg`) and WallX converts them itself.
- About 600 MB of free disk space for each video and fit you use on the lock screen.

The desktop video should work on macOS 15 and later. The lock screen video is not supported on older versions, which keep Apple's video wallpapers in a different place.

## Install

1. Download `WallX.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **WallX** to your Applications folder.
3. Open it. macOS will refuse the first time, because the app is not signed with a paid Apple developer certificate.
4. Open **System Settings → Privacy & Security**, scroll down to the message about WallX, and click **Open Anyway**.

You can also build it yourself, which avoids the warning:

```bash
git clone https://github.com/late-cat/WallX.git
cd WallX
./build.sh
open build/WallX.app
```

Building needs only Apple's Command Line Tools (`xcode-select --install`), not Xcode.

## First use

1. Click **Add Video…**, or drop a video on the window.
2. Choose where it shows: **Lock Screen & Desktop**, **Lock Screen** or **Desktop**. The desktop changes at once.
3. For the lock screen, WallX converts the video. A short clip takes about a minute; you only wait once per video.
4. In **System Settings → Wallpaper**, select the Apple video wallpaper WallX names (for example "Golden Gate Sunset"). This is needed once. If you have never downloaded one of Apple's video wallpapers, click any of them there first so macOS downloads it.

Lock your Mac (Control-Command-Q) to see it.

## The three modes

The switch under the previews chooses where your video plays. The two previews always show what each screen will display, marked **Live** for video and **Still** for a picture.

### Lock Screen & Desktop

The video is live on both. When you unlock, the desktop video carries on from the moment the lock screen reached.

### Lock Screen

The video plays on the lock screen only, and the desktop shows a picture.

![Lock Screen mode, with a picture chosen for the desktop](docs/lock-screen-mode.png)

Choose the desktop picture in one of three ways:

- click a thumbnail under **Desktop picture** (the video's own still frame, or a picture you used before);
- **Choose a Picture…** for any image file;
- **Pick in Wallpaper Settings…** to use Apple's own picker. Pick any still wallpaper there as usual, including ones macOS downloads: WallX moves it to the desktop and switches the system back to the video, so the lock screen keeps playing it.

### Desktop

The video plays on the desktop only. The lock screen shows your normal macOS wallpaper, which you can choose under **Lock screen picture** or in System Settings.

![Desktop mode, with a picture chosen for the lock screen](docs/desktop-mode.png)

### Fit to screen

**Fill** covers the whole screen and crops what doesn't fit, **Fit** shows the whole video with bars, and **Stretch** fills the screen without cropping. The desktop changes at once. On the lock screen the fit is part of the converted file, so the first time a video is used with a new fit it converts once more.

## Converting

The first time a video goes on the lock screen, WallX converts it and shows the progress. A short clip takes about a minute. The converted copy is kept, so switching back to that video later is instant.

![A video being converted for the lock screen](docs/converting.png)

## Library and storage

The **Library** page holds every video you have added. Click one to use it; right-click it to remove it.

![The library, with storage for each video](docs/library.png)

The **Storage** section shows what the library takes on disk, video by video:

- the size of each original;
- each converted lock screen copy (one per fit used, about 550 MB each), with a ✕ to remove just that copy;
- a trash button to remove a video and all its copies (WallX asks first; the file you added it from is not touched);
- **Remove All Converted Copies**, which keeps the videos. A removed copy is made again the next time it is needed.

## Settings

![Settings](docs/settings.png)

| Setting | What it does | Default |
| --- | --- | --- |
| **Open WallX at login** | Starts WallX with your Mac, so the desktop video is there after a restart. The lock screen video works even when WallX is not running. | Off |
| **Pause on battery** | The desktop shows a still frame while the Mac is unplugged. | Off |
| **Pause in Low Power Mode** | The same, whenever Low Power Mode is on. | On |
| **Keep the display on after locking** | macOS turns the display off about 5 seconds after you lock if nothing is touched. This keeps it on for 15 seconds to 2 minutes so the video can be seen, then lets it sleep as usual. Longer uses more battery. | 30 seconds |
| **Video wallpaper to replace** | Which of Apple's video wallpapers gives up its place to your video. The menu lists the ones downloaded on your Mac; with only one, there is nothing to choose. Apple's original is kept and comes back when you turn WallX off. | The first one found |
| **Turn Live Wallpaper Off** | Goes back to the Mac's own wallpaper on both screens. The same as the switch at the bottom of the sidebar. | |

The desktop video also pauses by itself whenever you can't see it: when windows cover the desktop, when the display sleeps, and while the Mac is locked. It never keeps the display awake.

WallX lives in the menu bar. Closing the window does not quit it; the menu bar icon reopens the window, pauses the desktop video, turns live wallpaper off, or quits.

## Turning it off and uninstalling

- **Off:** use the Live wallpaper switch at the bottom of the sidebar (or in the menu bar). Apple's video goes back in its place, the desktop video stops, and nothing keeps running. Your library is kept.
- **Uninstall:** turn it off, quit WallX, delete the app, and delete `~/Library/Application Support/WallX` (your library and the backup of Apple's video).

## How it works

**Desktop.** WallX opens a borderless window just above the system wallpaper and below the desktop icons, on every display, and plays the video there with `AVPlayerLooper`. It stops decoding when windows cover the desktop, when the display sleeps and while the Mac is locked, and it never keeps the display awake.

**Lock screen.** macOS keeps its downloaded video wallpapers in `~/Library/Application Support/com.apple.wallpaper/aerials/videos/`. WallX backs up one of them and puts your converted video in its place, keeping the file's size, date and download tags.

Simply renaming a video into that folder does not work: it plays once and then freezes or goes black. The reason is in how the system's wallpaper player works. Apple's files are 240 fps HEVC with *temporal levels*, and the player shows only the lower levels during normal playback, then steps up through the higher ones to slow the video to a stop when you unlock. A file without that level information fails at that step (`VideoSampleReadingErrors`, code 4: `noTemporalInfo`), and the player stays dead.

So WallX converts each video to what the player expects:

- HEVC Main 10, 3840×2160, 240 fps, encoded with the Mac's hardware encoder (VideoToolbox) with temporal layers;
- sample-level temporal information relabelled into the five levels Apple's files use, with the 60 fps frames in the levels the player shows;
- the clip repeated to about five minutes, because the player hiccups each time a file ends.

**Between the two.** When both are live, WallX reads from the system log where the lock screen video started, keeps the desktop video running unseen in step with it for the first 45 seconds of a lock, and fades it in on unlock. The other direction cannot be made seamless: macOS always resumes the lock screen video from where it last stopped.

## Limits

- **Unofficial.** WallX relies on how macOS 27 stores and plays its wallpapers. A macOS update can change that; the desktop video would keep working, the lock screen video might not until WallX is updated.
- **One manual step.** macOS has no way for an app to select a video wallpaper, so you select the replaced one in System Settings once.
- **The lock screen video starts from where it last stopped**, so there is a small change of picture at the moment you lock.
- **Not notarised.** See the note under Install.

## Troubleshooting

| What you see | What to do |
| --- | --- |
| The lock screen shows a still picture or Apple's own video | In System Settings → Wallpaper, select the video wallpaper WallX names. WallX shows a warning when macOS is set to something else. |
| The lock screen is black or frozen | Turn Live wallpaper off and on again. This reinstalls the video and restarts the system's wallpaper service. |
| "macOS can't read this video format" | The file is WebM or MKV and ffmpeg is not installed. Install ffmpeg, or use an MP4 or MOV. |
| The Dock shows a blank icon | macOS caches icons; quit and reopen WallX. |

## Licence

MIT © 2026 Bapi Mondal ([late-cat](https://github.com/late-cat)). See [LICENSE](LICENSE).

WallX is a personal project and is not affiliated with Apple.
