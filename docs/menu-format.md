# The menu file (menu.json)

This describes what the current code accepts. Working files are in [examples/](../examples/).

## Where it lives and how it reloads

`~/Library/Application Support/Tacquin/menu.json`

- Tacquin watches the file and reloads it shortly after a save. The new menu applies while the ring is closed. The status item also has "Reload menu".
- With no file, Tacquin uses the menus it ships with (`app/Sources/ShellCore/Starter.swift`): `default`, `dock` and `windows`.
- To check a file: `.build/release/tacquin check menu <path>` from the repository folder, once built. It prints each problem and each disabled node, and changes nothing.
- To check and install: `./go menu <file>`. It backs up the current menu first.

## Smallest valid file

```json
{ "schema": 2,
  "menus": { "default": { "nodes": [
    { "id": "one", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 1 } } },
    { "id": "hide", "kind": "leaf", "action": { "type": "hide" } } ] } } }
```

## File shape (schema 2)

```json
{ "schema": 2,
  "revision": 1,
  "writer": "hand",
  "menus": {
    "default": { "nodes": [
      { "id": "snaps", "kind": "branch", "label": "Windows", "use": "snaps" },
      { "id": "hide", "kind": "leaf", "action": { "type": "hide" } } ] },
    "web": { "nodes": [
      { "id": "snaps", "kind": "branch", "label": "Windows", "use": "snaps" },
      { "id": "search", "kind": "leaf", "action": { "type": "openURL", "url": "https://duckduckgo.com/" } } ] } },
  "rings": {
    "snaps": { "nodes": [
      { "id": "left", "kind": "leaf", "action": { "type": "snapWindow", "to": "left" } },
      { "id": "right", "kind": "leaf", "action": { "type": "snapWindow", "to": "right" } } ] } },
  "apps": [
    { "bundleID": "com.apple.Safari", "menu": "web" },
    { "prefix": "com.jetbrains.", "menu": "web" } ],
  "clipboard": { "maxItems": 5, "maxAgeHours": 1, "excludeApps": ["com.apple.Terminal"] } }
```

- `schema` and `menus` are required. Everything else is optional.
- `menus`: named root rings. `default` is the fallback; without it the built-in menu is the default.
- `rings`: shared rings. A branch places one with `"use": "<name>"`. A shared ring cannot itself contain `use`, and one menu can use it only once. Tacquin Config opens and edits a shared ring as a folder, and keeps the ones no menu uses; only an edit of the file by hand adds or removes one.
- `apps`: which menu an app gets. Each row has `menu` and exactly one of `bundleID` or `prefix`. A prefix ends with a dot and has two or more parts. An exact id wins, then the longest prefix, then `default`. Case is ignored.
- `clipboard`: can only lower Tacquin's own clipboard limits or exclude more apps.
- `dial`: the menus on the two-finger dial, clockwise from the top: `"dial": ["default", "This app", "web"]`. 1 to 6 names, none twice, each a menu in the file, `default`, or `This app` (the open app's own commands). One that is not there when the dial opens is left out: `This app` in an app that has none, or a menu dropped for a mistake. The menu that is open is always on the dial: last, or in the last place of 6. With fewer than 2 no dial opens. Without the key: `default`, `This app`, then the rest by name, up to 6. An older Tacquin ignores the key.
- Ring order: the first node is straight up, the rest go clockwise.

A schema 1 file (`"schema": 1` with a single `"menu": { "nodes": [...] }`) still loads. It has no `apps` or `rings`.

## Node fields

| Field | Meaning |
|---|---|
| `id` | Required. 1-64 characters of `a-z`, `0-9`, `-`. Unique within a menu |
| `kind` | Required. `leaf`, `branch` or `empty` |
| `label` | Optional, up to 40 characters |
| `icon` | Optional, `{ "symbol": "<name>" }`. An [SF Symbol](https://developer.apple.com/sf-symbols/) name; it replaces the icon the node would show. A name your macOS does not have is ignored, and `quit` always keeps its own icon. Leave it out on an app to show the app's own icon |
| `action` | For a `leaf` |
| `ring` | For a `branch`: `{ "nodes": [...] }` or a dynamic source |
| `use` | For a `branch`, instead of `ring`: the name of a shared ring |

```json
{ "id": "docs", "kind": "branch", "label": "Docs", "ring": { "nodes": [
  { "id": "swift", "kind": "leaf", "action": { "type": "openURL", "url": "https://www.swift.org" } },
  { "id": "gap", "kind": "empty" } ] } }
```

## Actions

Each snippet is the value of a leaf's `action`.

Open the pinned app at Dock position 1-12 (Finder is 1):

```json
{ "type": "openApp", "app": { "dock": 2 } }
```

Open an app by bundle id:

```json
{ "type": "openApp", "app": { "bundleID": "com.apple.Notes" } }
```

Open the k-th running app (1-16, in launch order):

```json
{ "type": "openApp", "app": { "running": 1 } }
```

Open a web page (http or https):

```json
{ "type": "openURL", "url": "https://www.apple.com" }
```

Open a document or folder (absolute path, or starting `~/`):

```json
{ "type": "openFile", "path": "~/Documents" }
```

Open the k-th recent document (1-16, see Dynamic sources):

```json
{ "type": "openFile", "recent": 1 }
```

Raise window 1-8 of the app under the cursor:

```json
{ "type": "raiseWindow", "index": 1 }
```

Copy the k-th newest clipboard item (1-15, see Dynamic sources):

```json
{ "type": "copyClip", "index": 1 }
```

Move the window under the cursor. `to` is one of `left`, `right`, `top`, `bottom`, `topLeft`, `topRight`, `bottomLeft`, `bottomRight`, `maximize`, `center`, `restore`, `nextDisplay`, `previousDisplay`:

```json
{ "type": "snapWindow", "to": "maximize" }
```

Open 2-8 things in order, each with exactly one of `app`, `url` or `path`:

```json
{ "type": "openSet", "items": [ { "app": "com.apple.TextEdit" }, { "url": "https://www.apple.com" }, { "path": "~/Desktop" } ] }
```

Draw a screen area to capture, to `clipboard` or to `file` (on the Desktop):

```json
{ "type": "screenshotArea", "to": "clipboard" }
```

Bring back the app that was in front before (with none, the pick does nothing):

```json
{ "type": "backToApp" }
```

Show the app Tacquin last hid (within 10 minutes; otherwise the pick does nothing):

```json
{ "type": "unhideLast" }
```

Reopen the app Tacquin last quit (within 10 minutes, and only if it is not running; otherwise the pick does nothing):

```json
{ "type": "reopenLastQuit" }
```

Show the shelf beside the pointer, to drag out all the files on it at once. It needs "Drop ring" switched on in the menu-bar item; until then the pick says so. An older Tacquin shows this node disabled:

```json
{ "type": "shelf" }
```

Hide the app under the cursor:

```json
{ "type": "hide" }
```

Show the app under the cursor in Finder:

```json
{ "type": "reveal" }
```

Quit the app under the cursor (see placement rules below):

```json
{ "type": "quit" }
```

Reserved, not working in this build: `runShortcut`, and URL schemes other than http and https (such as `mailto`).

## Dynamic sources

A branch can fill its ring from a list instead of naming nodes. All three fields are required, and `nodes` must be absent. The ring holds items `start` to `start + count - 1`, with `count` from 2 to 8. Node ids become `<branch id>-<k>`. A menu's root ring cannot be a source.

```json
{ "id": "apps", "kind": "branch", "label": "Apps", "ring": { "source": "running", "count": 8, "start": 1 } }
```

| `source` | Items | Conditions |
|---|---|---|
| `dock` | Pinned Dock apps | Positions 1-12 |
| `windows` | Windows of the app under the cursor | Positions 1-8 |
| `running` | Running apps, oldest first | Positions 1-16 |
| `clipboard` | Clipboard history, newest first | Clipboard history must be switched on in the status item. Only items 1-7 are filled; higher positions stay empty |
| `recent` | Recently used documents | Recent files must be switched on in the status item; until then these nodes load disabled. Only the newest 8 are filled. The ring shows each file's name and its type's icon |
| `snap` | The eight window positions, each slot pointing the way it snaps | `count` must be 8 and `start` 1 |

## Limits

- 2 to 8 nodes in each ring, empty ones included.
- At most 8 rings deep, counting the root.
- At most 512 nodes in one menu.
- At most 32 menus, 32 shared rings and 64 app rows.
- URL up to 2048 bytes, path up to 1024 bytes.
- File up to 256 KB, and brackets nested at most 32 deep.
- The file must be a regular file (not a symlink), owned by you, and not writable by group or others (`chmod 600`).

## Disabled nodes

A disabled node stays in its place, dimmed, and the rest of the menu loads. This happens for:

- an unknown action type, a missing or wrong action field, or a `leaf` without an action;
- an action's number (`dock`, `running`, `recent`, `index`) outside its range, or an unknown `to` value;
- a bundle id with characters outside `A-Z a-z 0-9 . - _`;
- a URL that is not http or https, has no host, or contains a space;
- a path that is not absolute, contains `..`, or has a launcher extension (apps, scripts, installers, disk images, `.webloc` and similar). Tacquin checks the target again when you pick it, and also refuses packages and executables;
- an `openSet` with fewer than 2 or more than 8 items, or any bad item;
- a `branch` with no ring, a `use` that names no shared ring, or both `ring` and `use`;
- `quit` on a root ring, or overlapping the direction of the branch that opens its ring. Small rings have wide slots, so put it well away, for example opposite.

A node can also be dimmed while you use it: for example a Dock position with no app, an app that is not installed, or `quit` on Finder.

## A bad file

These reject the whole file:

- invalid JSON, a missing required field, an unknown `kind`, a wrong type outside an action, or a newer `schema`;
- a bad or over-long id, name or label, or an over-long URL or path;
- a bad app row, a bad `clipboard` value, a bad `dial`, or a shared ring that contains `use`;
- too many nodes, menus, shared rings or app rows;
- a file that is too large, nested too deeply, a symlink, not owned by you, or writable by others.

These reject the file when they are in `default`. In another menu they drop only that menu, and its apps get `default`:

- a ring of fewer than 2 or more than 8 nodes, more than 8 rings deep, or a duplicate id;
- an unknown `source`, a `count` outside 2-8, `snap` other than 8 from 1, or a source as the root ring;
- a shared ring used twice in one menu.

When a file is rejected, Tacquin:

1. keeps the menu it already has;
2. at launch, uses the last good copy (`menu.lastgood.json`, saved by Tacquin);
3. failing that, uses the built-in menu.

## Examples

| File | Shows |
|---|---|
| [menu-6-4.json](../examples/menu-6-4.json) | Schema 1: nested rings, apps, web pages, folders |
| [menu-apps.json](../examples/menu-apps.json) | Schema 1: apps by bundle id, reveal, hide, quit |
| [menu-per-app.json](../examples/menu-per-app.json) | Different menus per app, with shared rings |
| [menu-snap.json](../examples/menu-snap.json) | Window snapping, `snap` and `dock` sources |
| [menu-screenshot.json](../examples/menu-screenshot.json) | Screen area capture |
| [menu-undo.json](../examples/menu-undo.json) | Back, unhide and reopen |
| [menu-workspace.json](../examples/menu-workspace.json) | Opening several things at once |
| [menu-feature-test.json](../examples/menu-feature-test.json) | Most actions and sources in one menu |
