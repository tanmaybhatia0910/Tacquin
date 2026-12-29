// Platform — the menu file loader (docs/18 §3, slice M6). Reads `~/Library/Application Support/Tacquin/menu.json` on its
// own background queue (never the Input or Touch thread, never at open), checks it before decoding, validates it with
// ShellCore's MenuValidate, and hands the app one `MenuLoad` per load; the app sends `menuChanged` to the reducer, which
// applies it only while the HUD is closed.
//
// Order of checks, cheapest and safest first: open with O_NOFOLLOW (a symlink is refused) and O_NONBLOCK (a FIFO cannot
// block the open); fstat the descriptor: a regular file, owned by this user, not writable by group or others, at most
// 256 KB; read at most 256 KB + 1 bytes; a bracket-depth pre-scan; only then the JSON decode and the validator.
// Since P2 (docs/19 §3) a file is schema 1 or 2: schema 1 is migrated in memory (`MenuFile.migrate1to2`, never written
// back); a bad non-default menu is dropped by the validator and its apps get `default`; a rejected file still takes
// the chain below (keep the menu in memory; at launch the last good copy, else the built-in menu).
//
// WRITES: exactly one file, `menu.lastgood.json` in the same folder, atomically (temp file, fsync, rename), when a new
// valid menu.json is accepted. It never writes, creates, moves or deletes menu.json or the folder (§3 "Who may write":
// Tacquin Config, or the owner by hand). PRIVACY: the log gets reason codes and counts only, never the file's contents.
// Since the rename (docs/19 Q13) the folder also holds LogWriter's `logs/` and RunLock's `run.lock`; neither is menu.json,
// so neither starts a load (only menu.json's signature does).
// SPEC NOTE: the folder's own mode is not checked; every check runs on the opened file, so a file swapped in by anyone
// else fails the owner check. SPEC NOTE: ACLs are not read (§3 names group and other write bits).
// SPEC NOTE: no menu.json is not a problem: the built-in menu, and no fallback to the last good copy (deleting the file
// is the recovery). The last good copy is for a menu.json that is there and rejected, at launch only (§3).
import Darwin
import Foundation
import ShellCore

public enum MenuProblem: Error, Equatable, Sendable {
    case missing
    case symlink
    case notRegularFile
    case notOwned
    case writableByOthers
    case tooLarge
    case tooDeep
    case unreadable(Int32)
    case notJSON(String)
    case newerSchema(Int)
    case rejected([String])

    /// For the log: a fixed reason code, nothing from the file.
    public var code: String {
        switch self {
        case .missing: return "missing"
        case .symlink: return "symlink"
        case .notRegularFile: return "not_regular_file"
        case .notOwned: return "not_owned"
        case .writableByOthers: return "writable_by_others"
        case .tooLarge: return "too_large"
        case .tooDeep: return "too_deep"
        case .unreadable: return "unreadable"
        case .notJSON: return "not_json"
        case .newerSchema: return "newer_schema"
        case .rejected: return "invalid"
        }
    }

    /// For the log: how many problems (the validator's count; 1 otherwise).
    public var count: Int {
        if case .rejected(let r) = self { return r.count }
        return 1
    }

    /// For the status item and `check menu`: plain words. May quote the file's own ids or a parse position; never logged.
    public var text: String {
        switch self {
        case .missing: return "no such file"
        case .symlink: return "the file is a symbolic link (refused)"
        case .notRegularFile: return "not a regular file"
        case .notOwned: return "the file is not owned by you"
        case .writableByOthers: return "the file is writable by group or others (chmod 600 it)"
        case .tooLarge: return "the file is over \(MenuStore.maxBytes / 1024) KB"
        case .tooDeep: return "nested deeper than \(MenuStore.maxNesting) brackets"
        case .unreadable(let e): return "the file cannot be read (\(String(cString: strerror(e))))"
        case .notJSON(let why): return why
        case .newerSchema(let n): return "menu needs a newer Tacquin (schema \(n))"
        case .rejected(let r): return "\(r.first ?? "?")\(r.count > 1 ? " (and \(r.count - 1) more)" : "")"
        }
    }
}

/// One load of menu.json and what it did.
public struct MenuLoad: Sendable {
    public enum Source: String, Sendable {
        case builtin = "built-in"
        case custom
        case lastGood = "last good copy"
    }

    /// Where the active menu now comes from.
    public let source: Source
    /// The active menu after this load.
    public let menu: ValidatedMenu
    /// The active menu changed: the app sends `menuChanged`.
    public let changed: Bool
    /// What was wrong with menu.json this time; nil when it loaded or is absent.
    public let problem: MenuProblem?
    public let wroteLastGood: Bool
}

public final class MenuStore: @unchecked Sendable {   // every var below is touched on `q` only
    public static let maxBytes = 256 * 1024
    /// Bracket depth, checked before decoding (Foundation's decoder would otherwise recurse to about 512). A valid menu
    /// needs 3 per ring plus 3 (envelope, an action and its `app`): 27 at `maxDepth` 8, and schema 2's `menus` one more
    /// (28); the rest is room for unknown keys, whose nesting counts too.
    public static let maxNesting = 3 * CompiledMenu.maxDepth + 8
    /// 250 ms (§3), so a save in several steps loads once.
    static let debounce = DispatchTimeInterval.milliseconds(250)

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Tacquin", isDirectory: true)
    }

    public let directory: URL
    public var menuPath: String { directory.appendingPathComponent("menu.json").path }
    public var lastGoodPath: String { directory.appendingPathComponent("menu.lastgood.json").path }

    private let q = DispatchQueue(label: "tacquin.menu", qos: .utility)
    private var activeSource = MenuLoad.Source.builtin
    private var activeBytes: Data?
    private var activeMenu: ValidatedMenu
    /// What is used while there is no menu file: App passes the starter menus (ShellCore/Starter.swift), for each side of `recent`.
    private let starters: (off: ValidatedMenu, on: ValidatedMenu)
    private var starter: ValidatedMenu { recent ? starters.on : starters.off }
    private var loaded = false
    private var onLoad: (@Sendable (MenuLoad) -> Void)?
    private var watch: DispatchSourceFileSystemObject?
    private var timer: DispatchSourceTimer?
    private var pending: DispatchWorkItem?
    private var signature: [Int64]?

    /// docs/19 D3: the recent-files gate every load compiles with (App passes RecentFiles.probePassed()).
    public private(set) var recent: Bool

    /// The status item's Recent files switch: the menu in memory is compiled again with the new gate, from the same bytes,
    /// and sent as changed (even while menu.json itself is broken; its problem is reported as before).
    public func setRecent(_ on: Bool) {
        q.async { [self] in
            guard recent != on else { return }
            recent = on
            if let bytes = activeBytes {
                guard case .success(let menu) = MenuStore.decode(bytes, recent: on) else { return }
                activeMenu = menu
            } else {
                guard starters.on != starters.off else { return }
                activeMenu = starter
            }
            guard let onLoad else { return }
            let l = load()
            onLoad(MenuLoad(source: l.source, menu: l.menu, changed: true, problem: l.problem, wroteLastGood: l.wroteLastGood))
        }
    }

    /// `directory` is injectable for tests, which always pass a temporary folder.
    public init(directory: URL = MenuStore.defaultDirectory, recent: Bool = false, starter: ValidatedMenu = .builtin, starterRecent: ValidatedMenu? = nil) {
        self.directory = directory; self.recent = recent; starters = (starter, starterRecent ?? starter); activeMenu = recent ? starters.on : starter
    }

    // MARK: Checks (read-only; also `tacquin check menu`)

    /// The descriptor checks, pure so the selftest can show each refusal (a wrong owner cannot be made without root).
    public static func statProblem(mode: mode_t, uid: uid_t, size: Int64, ownUID: uid_t) -> MenuProblem? {
        guard mode & S_IFMT == S_IFREG else { return mode & S_IFMT == S_IFLNK ? .symlink : .notRegularFile }
        guard uid == ownUID else { return .notOwned }
        guard mode & (S_IWGRP | S_IWOTH) == 0 else { return .writableByOthers }
        guard size <= Int64(maxBytes) else { return .tooLarge }
        return nil
    }

    /// The file's bytes after the descriptor checks, or why not. Never follows a symlink, never blocks on a FIFO,
    /// never reads more than `maxBytes + 1`.
    public static func read(_ path: String) -> Result<Data, MenuProblem> {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            let e = errno
            return .failure(e == ENOENT ? .missing : e == ELOOP ? .symlink : .unreadable(e))
        }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0 else { return .failure(.unreadable(errno)) }
        if let p = statProblem(mode: st.st_mode, uid: st.st_uid, size: Int64(st.st_size), ownUID: getuid()) { return .failure(p) }
        let data: Data
        do { data = try h.read(upToCount: maxBytes + 1) ?? Data() } catch { return .failure(.unreadable(EIO)) }
        return data.count <= maxBytes ? .success(data) : .failure(.tooLarge)
    }

    /// Whether `{`/`[` nesting outside strings passes `limit`. One pass, stops at the first excess.
    public static func nestingExceeds(_ d: Data, limit: Int) -> Bool {
        var depth = 0, inString = false, escaped = false
        for b in d {
            if inString {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false }
            } else if b == 0x22 {
                inString = true
            } else if b == 0x7B || b == 0x5B {
                depth += 1
                if depth > limit { return true }
            } else if b == 0x7D || b == 0x5D {
                depth = max(0, depth - 1)
            }
        }
        return false
    }

    /// Bytes to a validated menu: byte cap, nesting pre-scan, decode (schema 1 or 2), schema, validator. `home`: where
    /// `~/` openFile paths point (docs/19 §3). `recent`: the D3 gate (off unless App read a recorded probe pass).
    public static func decode(_ d: Data, home: String = FileManager.default.homeDirectoryForCurrentUser.path, recent: Bool = false)
        -> Result<ValidatedMenu, MenuProblem> {
        guard d.count <= maxBytes else { return .failure(.tooLarge) }
        guard !nestingExceeds(d, limit: maxNesting) else { return .failure(.tooDeep) }
        let file: MenuFile
        do { file = try JSONDecoder().decode(MenuFile.self, from: d) } catch { return .failure(.notJSON(describe(error))) }
        if file.schema > MenuFile.schema { return .failure(.newerSchema(file.schema)) }
        switch ValidatedMenu.compile(file, home: home, recent: recent) {
        case .success(let m): return .success(m)
        case .failure(let r): return .failure(.rejected(r.reasons))
        }
    }

    /// Read, then decode. Read-only.
    public static func load(_ path: String, recent: Bool = false) -> Result<(menu: ValidatedMenu, bytes: Data), MenuProblem> {
        read(path).flatMap { bytes in decode(bytes, recent: recent).map { ($0, bytes) } }
    }

    /// `tacquin check menu`'s verdict on a valid file (docs/19 §3, P2): each menu with its rings and the nodes that load
    /// disabled, each dropped menu and why, and the menu each app row gets. Pure. Quotes the file's names and ids, so it
    /// is printed, never logged.
    public static func report(_ m: ValidatedMenu, bytes: Int) -> [String] {
        let s = m.set
        var out = ["VALID: \(s.menus.count) menus (\(s.dropped.count) dropped), \(m.file.apps.count) app rows, \(bytes) bytes"]
        for (name, c) in s.menus.sorted(by: { $0.key < $1.key }) {
            let builtIn = m.file.menus[name] == nil ? " (the built-in menu: the file has no default)" : ""
            out.append("menu \(name): \(c.nodeCount) nodes in \(c.rings.count) rings, \(c.disabledCount) disabled\(builtIn)")
            for (path, ring) in c.rings.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
                let names = ring.map { n in n.id + (n.kind == .branch ? " ▸" : "") + (n.disabled != nil ? " (disabled)" : "") }
                out.append("  ring \(path) (\(ring.count)): \(names.joined(separator: ", "))")
                for n in ring { if let why = n.disabled { out.append("    disabled in place: \(n.id): \(why)") } }
            }
        }
        for (name, why) in s.dropped.sorted(by: { $0.key < $1.key }) {
            out.append("DROPPED menu \(name): its apps get default")
            out += why.map { "  - \($0)" }
        }
        for (i, row) in m.file.apps.enumerated() {
            let app = row.bundleID.map { "bundleID \($0)" } ?? "prefix \(row.prefix ?? "")"
            out.append("apps[\(i)] \(app) -> " + (s.menus[row.menu] != nil ? row.menu : "default (menu \(row.menu) dropped)"))
        }
        if let c = s.clipboard {
            out.append("clipboard (only ever lowers Tacquin's own limits): maxItems \(c.maxItems.map(String.init) ?? "-"), "
                       + "maxAgeHours \(c.maxAgeHours.map { "\($0)" } ?? "-"), excludeApps \(c.excludeApps?.count ?? 0) added")
        }
        return out
    }

    /// A decode error in plain words; Foundation's syntax message carries the line and column.
    static func describe(_ e: Error) -> String {
        func at(_ path: [CodingKey]) -> String {
            path.isEmpty ? "" : " at " + path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        let text: String
        switch e as? DecodingError {
        case .dataCorrupted(let c)?:
            let detail = (c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? c.debugDescription
            text = "not valid JSON\(at(c.codingPath)): \(detail)"
        case .keyNotFound(let k, let c)?: text = "missing \"\(k.stringValue)\"\(at(c.codingPath))"
        case .typeMismatch(_, let c)?, .valueNotFound(_, let c)?: text = "wrong type\(at(c.codingPath))"
        default: text = "not readable as JSON"
        }
        return String(text.prefix(200))
    }

    // MARK: The store

    /// One load now, on the caller's thread (tests); `start` and `reload` run it on the store's queue.
    @discardableResult
    public func reloadNow() -> MenuLoad { q.sync { load() } }

    /// Loads once, then watches the folder: a DispatchSource on it (a save by rename), plus a 1 s check of menu.json's
    /// identity, size and times (a write in place does not touch the folder; also R6's backstop, and it starts the
    /// folder watch once the folder exists). Changes are debounced. `onLoad` runs on the store's queue.
    public func start(_ onLoad: @escaping @Sendable (MenuLoad) -> Void) {
        q.async { [self] in
            self.onLoad = onLoad
            signature = MenuStore.signature(menuPath)
            onLoad(load())
            watchFolder()
            let t = DispatchSource.makeTimerSource(queue: q)
            t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            t.setEventHandler { [weak self] in self?.check() }
            t.resume()
            timer = t
        }
    }

    /// The status item's "Reload menu": load again now, whatever the watch saw (R6).
    public func reload() { q.async { [self] in schedule() } }

    /// Tests: stop watching.
    public func stop() {
        q.sync {
            timer?.cancel(); timer = nil
            watch?.cancel(); watch = nil
            pending?.cancel(); pending = nil
            onLoad = nil
        }
    }

    private func check() {
        watchFolder()
        let sig = MenuStore.signature(menuPath)
        guard sig != signature else { return }
        signature = sig
        schedule()
    }

    private func schedule() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, let onLoad = self.onLoad else { return }
            self.signature = MenuStore.signature(self.menuPath)
            onLoad(self.load())
        }
        pending = w
        q.asyncAfter(deadline: .now() + MenuStore.debounce, execute: w)
    }

    private func watchFolder() {
        guard watch == nil else { return }
        let fd = open(directory.path, O_EVTONLY | O_CLOEXEC)   // an event-only descriptor: reads nothing, changes nothing
        guard fd >= 0 else { return }                          // no folder yet: the 1 s check tries again
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: q)
        s.setEventHandler { [weak self] in
            guard let self, let w = self.watch else { return }
            if !w.data.isDisjoint(with: [.delete, .rename]) {
                w.cancel()                                     // the folder went away or moved: watch it again when back
                self.watch = nil
            }
            self.check()                                       // only a change to menu.json itself loads (not our own write)
        }
        s.setCancelHandler { close(fd) }
        s.resume()
        watch = s
    }

    /// menu.json's device, inode, size, mtime and ctime (lstat: a symlink is not followed); nil when absent.
    static func signature(_ path: String) -> [Int64]? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return [Int64(st.st_dev), Int64(st.st_ino), Int64(st.st_size), Int64(st.st_mtimespec.tv_sec), Int64(st.st_mtimespec.tv_nsec),
                Int64(st.st_ctimespec.tv_sec), Int64(st.st_ctimespec.tv_nsec)]
    }

    /// §3's chain. menu.json valid: it is active (and becomes the last good copy). Absent: the built-in menu. Rejected:
    /// the menu now in memory stays; at launch (nothing loaded yet) the last good copy, checked the same way, else the
    /// built-in menu.
    private func load() -> MenuLoad {
        let first = !loaded
        loaded = true
        let fresh = first && starter != .builtin       // App itself starts with the built-in menu
        switch MenuStore.load(menuPath, recent: recent) {
        case .success(let (menu, bytes)):
            let changed = activeSource != .custom || activeBytes != bytes
            activeSource = .custom; activeBytes = bytes; activeMenu = menu
            let wrote = changed && writeLastGood(bytes)
            return MenuLoad(source: .custom, menu: menu, changed: changed, problem: nil, wroteLastGood: wrote)
        case .failure(.missing):
            let changed = activeSource != .builtin || fresh
            activeSource = .builtin; activeBytes = nil; activeMenu = starter
            return MenuLoad(source: .builtin, menu: starter, changed: changed, problem: nil, wroteLastGood: false)
        case .failure(let p):
            if first, case .success(let (menu, bytes)) = MenuStore.load(lastGoodPath, recent: recent) {
                activeSource = .lastGood; activeBytes = bytes; activeMenu = menu
                return MenuLoad(source: .lastGood, menu: menu, changed: true, problem: p, wroteLastGood: false)
            }
            return MenuLoad(source: activeSource, menu: activeMenu, changed: fresh, problem: p, wroteLastGood: false)
        }
    }

    /// The one file Tacquin writes: `menu.lastgood.json`, only when its bytes differ. A temp file in the same folder
    /// (O_EXCL, O_NOFOLLOW, 0600), fsync, then rename(2) over the old copy, so a reader sees the old or the new file.
    /// It never creates the folder: if the folder is gone, nothing is written.
    private func writeLastGood(_ bytes: Data) -> Bool {
        if case .success(let old) = MenuStore.read(lastGoodPath), old == bytes { return false }
        let tmp = directory.appendingPathComponent(".menu.lastgood.json.\(getpid()).tmp").path
        unlink(tmp)  // a stale temp from a crashed run with a reused pid would otherwise block every later write
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        let written = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        let synced = fsync(fd) == 0
        close(fd)
        guard written == bytes.count, synced, rename(tmp, lastGoodPath) == 0 else {
            unlink(tmp)
            return false
        }
        return true
    }
}
