# Security

## Supported versions

Only the latest version is supported.

## Reporting a problem

Report privately through GitHub's private vulnerability reporting: open the repository's **Security** tab and choose **Report a vulnerability**. Please do not open a public issue.

## What Tacquin can do

- It has Accessibility access, so it can see and act on other apps' windows.
- It installs an event tap that swallows clicks and holds the pointer while the ring is open. With the two-finger wheel on, it also swallows trackpad scrolls then: a two-finger swipe switches rings.
- While the ring is open it notices scrolls, and that a key was pressed, never which one. It does not receive what you type in other apps, and does not ask for Input Monitoring.
- It opens the apps, links and files named in your menu file.
- While you drag something, a three-finger tap makes it check whether you are dragging files. With the Drop ring on, it also reads where they are, and whether Escape is down while the ring is up.
- With the Drop ring on, it moves or copies the files you drop on it into Desktop, Documents or Downloads, opens them in an app, or hands them to AirDrop.
- Of files you drop on its shelf it keeps where they are, in memory only, and hands them to the app you drag them to.
- If you allow them, it reads the clipboard (clipboard history) and captures an area of the screen (screenshot action).

## What it never does

- No network connections and no telemetry. (A drop on AirDrop is sent by macOS, after you choose who gets it.)
- No typing for you and no automatic pasting. The only keys Tacquin presses are brightness up and down, for the left edge of Edge controls (off by default).
- No shell or AppleScript text from the menu file is run.
- No file is replaced, merged or deleted by a drop; a taken name gets a number.
- Clipboard contents are never written to disk or to logs.

Anything that breaks one of these statements is a security bug.

## Limits

Tacquin is not sandboxed. Malware already running as you can do what you can do, with or without Tacquin.
