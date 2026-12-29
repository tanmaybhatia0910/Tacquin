# Tacquin

Tap three fingers. Your tools open at the cursor.

<!-- hero clip goes here -->

## What it does

Tacquin is a macOS app that opens a ring at the cursor on a three-finger tap; you pick an item by clicking a region of the trackpad, or by holding a finger there and lifting. The main point is that you design the menus yourself: nested rings with 2 to 8 items each, a different menu per app, edited in Tacquin Config, which comes inside the app.

## Features

- Open apps, links, files and folders
- Snap the window under the cursor (halves, quarters, maximize, center, other display)
- Raise a window, hide, reveal or quit the app under the cursor
- Workspaces: open a set of apps, links and files with one pick
- Screenshot of an area, to the clipboard or the Desktop
- Back to the previous app, unhide the app Tacquin last hid, reopen the app Tacquin last quit
- Clipboard history: draw a C while the ring is open (off until you switch it on)
- A ring that adapts to the open app: its own menus and commands, with nothing to set up
- Brightness and volume from the edges of the trackpad, and window swipes (both off until you switch them on)
- Drop ring: while you drag files, tap three fingers or shake the pointer, and drop them on AirDrop, a folder or an app (off until you switch it on)
- Shelf: drop files from several places on Shelf in the drop ring, then drag them all out at once, into a folder, a chat or a mail
- Rings of running apps and of recent files (recent files are off until you switch them on)
- Two-finger wheel (**experimental**): circle two fingers together to open an inner circle of your menus (2 to 6), go on to choose one, and lift to open it. It needs at least two menus in the menu file. Switch it off with "Two-finger wheel" in the menu-bar item.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon (that is what it is built and used on; Intel is untested)
- A trackpad. Tap to click may be on or off.

## Set up the trackpad first

Both of these compete with the three-finger tap:

- **System Settings > Trackpad > Point & Click > "Look up & data detectors"** must not be set to the three-finger tap.
- **Three-finger drag** should be off (System Settings > Accessibility > Pointer Control > Trackpad Options).

Tacquin reads these two settings and never changes them. While one is on, the setup window and the menu-bar item say so.

## Install

Choose one. Both put the same app in your Applications folder.

### A. One line (easiest)

Open **Terminal** (press Command and Space, type *Terminal*, press Return), paste this and press Return:

```sh
curl -fsSL https://github.com/tanmaybhatia0910/Tacquin/releases/latest/download/install.sh | bash
```

It downloads Tacquin, checks that the file and its signature are the right ones, puts it in Applications and opens it. It asks for no password. [Read it first](scripts/install.sh) if you like. To update later, quit Tacquin and paste the line again.

### B. Drag and drop

1. Download **Tacquin-….dmg** from the [Releases page](https://github.com/tanmaybhatia0910/Tacquin/releases/latest) and open it.
2. Drag Tacquin onto Applications, then open it from there.
3. macOS blocks it the first time, because the app is not notarized by Apple (that needs a paid developer account). Do what the picture shows:

![Click Done. In System Settings, open Privacy & Security, scroll to the bottom and click Open Anyway. Click Open Anyway again and confirm with your password or Touch ID.](site/open-anyway.png)

Only do this for a copy you downloaded from this repository. To check it, compare the output of `shasum -a 256 <file>` with `SHA256.txt` on the Releases page.

### Then follow Tacquin

Tacquin opens a small window that takes you through the rest, one step at a time: two switches in System Settings, then a first try with three fingers.

### Build from source

You need Apple's Command Line Tools (`xcode-select --install`); Xcode is not needed.

From the repository folder:

```sh
scripts/make-cert.sh   # once
./go app               # builds and opens Tacquin
```

The app is built into `dist/`. Source builds are self-signed: `make-cert.sh` creates a local certificate named "Tacquin Dev" in your login keychain, so that macOS keeps Tacquin's permissions across rebuilds. Without it the build is signed ad-hoc and you have to grant the permissions again after every rebuild.

## First five minutes

1. Start Tacquin. It lives in the menu bar. The first time, a window takes you through the permissions and a first try, one step at a time. Later it comes back only if a permission is missing.
2. Tap three fingers. A ring opens at the cursor. In most apps it holds that app's own menus. Circle two fingers to switch to the others that come with Tacquin: a general one (window places, Dock apps, folders, app, last app, screenshots), your Dock, and window places alone.
3. Click the region of the trackpad that matches the item, or hold a finger there and lift. An item with a child ring opens it.
4. To leave: press Escape, or tap three fingers (in a child ring this steps back one level). The ring also closes on its own after 10 seconds without input.
5. Choose **Edit Menu…** in the menu-bar item to open Tacquin Config and make your own menu: click an item and choose what it does. Every change is saved at once and loads by itself; Undo takes it back.

To use recent-files rings, choose **Recent files** in the menu-bar item. macOS asks for Desktop, Documents and Downloads, then Tacquin checks that Spotlight finds enough recent documents. If it stays off, a line under the switch says why. Switch it off the same way.

## The menu-bar item

| Item | What it does |
|---|---|
| Lines at the top | Whether the ring is on and why not, how often it opened, trackpad settings to change, which menu is loaded |
| Pause / Resume | Turns the ring off and on |
| Reload menu, Edit Menu… | Loads the menu file again; opens Tacquin Config |
| Two-finger wheel | On by default (experimental) |
| Adapt to the open app | On by default: in an app your menu file has no menu for, the ring shows that app's own menus |
| Window swipes | Off by default: with the pointer on a window's title bar, swipe two fingers left, right or to a corner to put it there, up to fill the screen, down to put it back |
| Bottom edge fits the app | Off by default: slide one finger along the bottom edge to switch tabs, or to zoom in apps without tabs, with the app's own menu commands |
| Edge controls | Off by default: slide one finger up or down the left edge of the trackpad for the brightness, the right edge for the volume |
| Drop ring | Off by default: while dragging a file, tap three fingers beside the finger that holds it, or shake the pointer sideways. A ring opens with Shelf, AirDrop, Desktop, Documents, Downloads and up to three apps that open the file. A folder moves the file, or copies it from another disk or with Option held; a name that is taken gets a number, and nothing is ever replaced. Letting go in the middle of the ring does nothing; outside it does what it always does |
| Shelf (5 files)…, Clear shelf | There while the shelf holds files; part of the Drop ring. Files you drop on Shelf stay where they are and wait on a small tile, up to 100. Click the tile to copy them all, for ⌘V in another app. Or drag them off the tile and they all go at once, as if you dragged them from Finder: a folder on the same disk moves them, Option copies. Dropped nowhere, they stay on the shelf. The x puts the tile away and keeps the files; Clear empties the shelf. Neither deletes a file. You can also put "Open the shelf" in a menu |
| Haptic feedback | On by default: a light tick when another item lights up, on trackpads that support it |
| Clipboard history, Clear clipboard history | Off by default; switching it off also clears it |
| Recent files | Off by default |
| Launch at login | Off by default; only in Tacquin.app |
| Quit Tacquin | Stops Tacquin and frees the pointer |

## Permissions

| Permission | Why | Without it |
|---|---|---|
| Accessibility | See and act on the app and window under the cursor; hold clicks and the pointer while the ring is open | The ring does not open |
| Input Monitoring | Close the ring on Escape, a key press or a scroll | The ring does not open |
| Desktop, Documents, Downloads | List recently used files by name in the ring (asked when you switch on Recent files); put files there that you drop on the Drop ring (asked at the first drop) | Files in a refused folder may be missing from the recent ring; a drop there fails and the file stays where it was |
| Screen Recording | Only for the screenshot action | The screenshot action does nothing; the menu-bar item says why |

## Privacy

Tacquin has no network code and no telemetry, and it never types or pastes for you. The only keys it presses are brightness up and down, when you slide along the left edge with Edge controls on. Links you pick are opened by your browser or other app.

| What | Details |
|---|---|
| Reads: trackpad | Finger positions, also while the ring is closed (to notice the tap) |
| Reads: input | Mouse clicks, pointer moves and scrolls while the ring is open; of a key press, only that one happened and whether it was Escape. With Drop ring on, also where the pointer goes while you drag, and Escape while its ring is up |
| Reads: system | The Dock's app list, installed and running apps, the app and window under the cursor, the menu bar of the app in front (command names, kept in memory only; switch off "Adapt to the open app" and "Bottom edge fits the app" to stop it), three trackpad settings (tap to click and the two above) |
| Reads: files | Your menu file; a Spotlight query for recently used documents, only if enabled. The ring shows their names, so anyone who can see your screen can read them; the names stay in memory and are never saved or logged, and the files' contents are never read. Of a drag, whether it holds files, so that the ring stays shut then; with Drop ring on, also where those files are, what kind they are and which apps open them. Where the files on the shelf are is kept in memory only, until they are dragged off or Tacquin quits |
| Reads: clipboard | Only if you switch clipboard history on. Kept in memory only, at most 15 text items for at most 24 hours. A screenshot to the clipboard reads only how often the clipboard changed, never what is on it |
| Writes: `~/Library/Application Support/Tacquin/` | `menu.json` and `menu.json.bak` (Tacquin Config), `menu.lastgood.json`, `recent-probe.pass`, `run.lock`, and run logs in `logs/` (codes and counts; no app or file names, titles, paths or clipboard text) |
| Writes: files | Only what you drop on the Drop ring: moved or copied into Desktop, Documents or Downloads. Nothing is replaced, merged or deleted. Files on the shelf are not touched; what you drag off it is moved, copied or sent by the app you drop it on |
| Writes: preferences | The clipboard history, two-finger wheel, haptic feedback, edge controls, bottom edge, window swipes, drop ring and adaptive menu switches, and that you closed the setup window |
| Writes: on your pick | The clipboard (a history item, or a screenshot to the clipboard); a screenshot file on the Desktop |

## Known limits

- Tacquin uses private macOS interfaces, loaded at run time. It cannot ship on the Mac App Store, and a macOS update may break it.
- Clipboard history skips items that an app marks as concealed or temporary. An app that sets no marker can have a password or other secret captured.

## Quit and recover

Choose **Quit Tacquin** from the menu-bar item. If the pointer or cursor is stuck, run this from the repository folder:

```sh
./go fix
```

It stops Tacquin and Tacquin Config and restores the pointer and cursor.

## Menus

Menus are JSON in `~/Library/Application Support/Tacquin/menu.json`. See the [menu format](docs/menu-format.md) and the files in [examples/](examples/). Install one with:

```sh
./go menu examples/menu-per-app.json
```

It validates the file and backs up your current menu first.

## Licence

Apache-2.0. See [LICENSE](LICENSE).
