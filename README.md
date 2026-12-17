# Notch

A Dynamic Island style player for the MacBook notch. While something plays,
hover over it to open the player. Click the artwork or title to go to
what is playing. Right-click the card (or open the app again) for options.

- `./build.sh` builds `build/Notch.app`
- `./build.sh test` runs the tests and renders UI snapshots into `build/test`

| File | Contents |
|---|---|
| `Sources/main.swift` | Window, sizes, mouse handling, options menu |
| `Sources/Views.swift` | All UI |
| `Sources/Player.swift` | Now playing, from any app |
| `Sources/ChromeSource.swift` | Receives the playing tab from the extension |
| `Sources/Captions.swift` | YouTube captions above the Dock |
| `Sources/Output.swift` | Sound output list |
| `Helper/` | Now Playing bridge |

It relies on MediaRemote, a private Apple API, so a macOS update may break it. No permissions needed.

## Optional: the Chrome extension

macOS sees Chrome as one player, so when one tab stops it keeps showing that tab even if another still plays.
The extension in `Extention/` fixes this: Notch then shows the tab that started playing most recently, and
returns to the previous one when it stops. Focus Mode in the right-click menu (on by default) goes further: one tab plays
at a time, and tabs it paused resume once nothing else plays. Load it once in `chrome://extensions` (Developer mode, Load unpacked).
With YouTube's CC turned on it also shows the captions above the Dock (the CC button on the card turns them off).
Without it, or when no tab plays, Notch uses what macOS reports. Test its logic with `node Tests/extension.test.mjs`.
