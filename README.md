# Notch

A small Dynamic Island–style player for the MacBook notch. Hover over the notch while something
plays, and a player card drops down under the menu bar. It works with any app that plays sound,
and it never covers the menu bar.

<p align="center"><img src="docs/player.png" width="560" alt="The player card under the notch"></p>

Some features are not in other notch apps:

- **YouTube captions above the Dock, word by word.** Turn on CC on YouTube and the captions follow
  you while you work in other windows. Each word appears as it is spoken, which is good for
  listening practice when learning a language.
- **Chrome tabs as separate players.** macOS sees Chrome as one player. With the extension, Notch
  shows the tab that started playing most recently, and goes back to the previous one when it stops.
- **Focus Mode.** One tab plays at a time. When a new tab starts, the old one pauses, and it resumes
  when nothing else is playing.

<p align="center"><img src="docs/captions.png" width="640" alt="Captions above the Dock"></p>

## What the card does

- Shows artwork, title (it scrolls when long), artist and a seek bar you can drag. The background and
  the bar take their colors from the artwork.
- Has previous, play/pause and next, like the F7, F8 and F9 keys. While the card is open, ← or A and
  → or D press previous and next, and S plays or pauses.
- Has an output button for speakers and headphones, at the right end of the buttons. It shows only
  when there are at least two outputs to choose from.
- Goes to the tab or app that is playing when you click the artwork or title.
- Has a small CC badge above the end of the bar that turns the captions above the Dock on or off. It
  shows only for YouTube tabs that have captions. While captions show, previous and next go by line
  instead of by track: previous goes to the start of the line being said, and pressing it again
  within a moment goes one more line back.
- Has a menu on right-click: Focus Mode, Open at Login and Quit Notch.

<p align="center"><img src="docs/youtube.png" width="560" alt="A YouTube tab, with the CC badge above the end of the bar"></p>

## Install

You need a MacBook with a notch (Apple silicon) and macOS 14 or later.

1. Download `Notch-….zip` from [Releases](../../releases) and unzip it. Put `Notch.app` anywhere,
   for example in Applications.
2. Open it. The app is not notarized by Apple, so macOS blocks it the first time. Go to
   **System Settings → Privacy & Security** and click **Open Anyway**. You can also run this command
   once:
   ```
   xattr -dr com.apple.quarantine /path/to/Notch.app
   ```
3. Play something and hover over the notch. Notch opens at login by default. To stop that,
   right-click the card and turn off **Open at Login**. When nothing plays, open the app again to
   get the same menu.

### The Chrome extension (optional)

You need the extension for the tab features and the captions. It works in Google Chrome.

1. Download `Notch-Extension-….zip` from Releases and unzip it to a folder you keep.
2. Open `chrome://extensions`, turn on **Developer mode**, click **Load unpacked** and choose that
   folder.
3. Open Notch at least once, so it registers itself with Chrome. Then reload the tabs that were
   already open.

The extension talks only to the Notch app on your Mac. It sends nothing anywhere else.

## Build from source

You need the Xcode command line tools.

```
./build.sh           # build/Notch.app
./build.sh test      # tests, plus UI snapshots in build/test
./build.sh docs      # the pictures in docs/
./build.sh release   # zips for sharing, in build/release
node Tests/extension.test.mjs   # extension tests
```

| File | Contents |
|---|---|
| `Sources/main.swift` | Window, sizes, mouse handling, options menu |
| `Sources/Views.swift` | All UI |
| `Sources/Player.swift` | Now playing, from macOS and from Chrome tabs, and the caption timing |
| `Sources/ChromeSource.swift` | Talks to the extension |
| `Sources/Captions.swift` | Captions above the Dock |
| `Sources/Output.swift` | Sound output list |
| `Helper/` | Now Playing bridge |
| `Extention/` | The Chrome extension |

## Notes

- Notch reads Now Playing through MediaRemote, a private Apple API. A macOS update may break it.
- It needs no permissions. It uses almost no CPU when nothing plays, and about 1% of one core while
  captions are showing.
- `kill -USR1 $(pgrep -f MacOS/Notch$)` writes what Notch knows to
  `~/Library/Application Support/Notch/debug.json`, for troubleshooting.
