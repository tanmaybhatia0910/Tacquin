![Tacquin. Tap three fingers. Your tools open at the cursor.](site/pictures/hero.png)

A free Mac app that turns the trackpad into a Swiss Army knife. No account, no network code, open source.

```sh
curl -fsSL https://github.com/tanmaybhatia0910/Tacquin/releases/latest/download/install.sh | bash
```

Paste that line into Terminal, or [install by drag and drop](#install). You need macOS 26, Apple silicon and a trackpad.

## How it works

![1: tap three fingers, and the ring opens at the cursor. 2: rest a finger on a side of the trackpad; it is the ring, so right is right. 3: lift, or click. It happens, and the ring is gone.](site/pictures/how-it-works.png)

Changed your mind? Press Escape. Or just three finger tap again.

## Every gesture

![Tap three fingers to open the ring. Rest on a side and lift, or click there, to pick. Swipe two fingers towards one of up to 8 rings, then lift, to switch to it. Off until you switch them on: draw a C while the ring is open for the clipboard history; slide along the left edge for brightness, the right edge for volume, the bottom edge for tabs or zoom; put the pointer on a title bar and swipe two fingers to place the window; shake files as you drag them to collect them.](site/pictures/gestures.png)

Switch them on in Tacquin's menu-bar icon.

## It fits the app you are in

![In Safari the ring shows Safari's own menus. One step in are the commands, with their shortcuts. Two fingers bring your other rings.](site/pictures/fits-the-app.png)

Off until you switch it on: choose **Adapt to the open app** in the menu-bar icon. It reads the open app's own menus.

## Collect files, drop them once

![1: drag files and shake. 2: drop them on Shelf. 3: drag them all out at once, into a chat for example.](site/pictures/shelf.png)

## Make it yours

![Tacquin Config: your menus on the left, the ring in the middle, and one question on the right: What should this do?](site/pictures/config.png)

Click an item, choose what it does. Choose **Edit Menu…** in the menu-bar icon. **Export or import…** there takes your menus to another Mac.

## Install

**One line.** Paste the line at the top into Terminal. It checks the download, puts Tacquin in Applications and opens it. [Read it first](scripts/install.sh) if you like. To update, quit Tacquin and paste it again.

**Drag and drop.** Get the **.dmg** from [Releases](https://github.com/tanmaybhatia0910/Tacquin/releases/latest), open it, drag Tacquin onto Applications and open it from there. macOS blocks it once, because Tacquin is not notarized by Apple (that needs a paid account):

![Click Done. In System Settings, open Privacy & Security, scroll to the bottom and click Open Anyway. Click Open Anyway again and confirm with your password or Touch ID.](site/open-anyway.png)

Only do this for a copy from this page; `SHA256.txt` in Releases has the checksums.

**Then one switch.** Tacquin shows you where:

![Switch on Tacquin under Accessibility, then try it: tap three fingers.](site/pictures/setup.png)

## Private

- No network code, no account, no telemetry.
- It never sees what you type, only that a key was pressed while the ring is open, which closes it.
- Clipboard history is off at first, kept in memory only, and gone after 24 hours.

One limit to know: it uses private macOS interfaces to read the trackpad, so a macOS update may break it for a while.

## More

[The whole guide](docs/guide.md): every switch, permission, privacy detail and limit · [Menu file format](docs/menu-format.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md)

<details>
<summary>Build from source</summary>

You need Apple's Command Line Tools (`xcode-select --install`); Xcode is not needed.

From the repository folder:

```sh
scripts/make-cert.sh   # once
./go app               # builds and opens Tacquin
```

The app is built into `dist/`. Source builds are self-signed: `make-cert.sh` creates a local certificate named "Tacquin Dev" in your login keychain, so that macOS keeps Tacquin's permissions across rebuilds. Without it the build is signed ad-hoc and you have to grant the permissions again after every rebuild.

</details>

Apache-2.0. See [LICENSE](LICENSE).
