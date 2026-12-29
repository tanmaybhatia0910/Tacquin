// Platform — the `recent` source of dynamic nodes (docs/19 §4, slice D3) and its owner-run probe (`tacquin probe recent`).
// READ-ONLY: one Spotlight query (MDQuery, synchronous, on this reader's own queue; never Main, never at open) for the
// documents last used in the past `days` days under the home folder, then `lstat` on the newest few. It reads, writes
// and indexes nothing and never polls; its one permission request (owner's instruction, 2026-11-18) opens Desktop,
// Documents and Downloads and closes them, reading no entry (`folderAccess`): when it is switched on, at launch, and after
// a refusal when the status menu opens. App refreshes it at
// launch and after a HUD close, at most every `minInterval`. The reducer gets ids only (`recentChanged`); the paths stay here, and an open looks its
// id up again (`path`) and goes through `openFile`'s guard (ActionExecutor.open, VerbGuard.openableFile).
// GATE (owner's instruction, 2026-11-16; the switch 2026-12-25): App runs this reader, and compiles menus with recent nodes
// enabled, only after a recorded pass (`probePassed()`). Two things record one, both through `check` and `record`: the
// status item's Recent files switch (`switchOn`; off removes it) and `tacquin probe recent`. The marker is the switch's memory.
// PRIVACY: no path or file name is ever logged, printed or in the reducer's state, events or effects; `Found`, `Chosen`,
// `Shown` and the reader print and mirror as counts only, and the probe's lines and its recorded line carry counts, timings
// and codes only. Names go one way (owner ruling, 2026-11-22): `onShown` -> App -> the HUD's own table, to be drawn.
// Launcher types are never offered (`offered`): a regular file with no execute bit, a content type, no launcher type or
// extension; a symlink, folder, bundle, unknown type or a file that cannot be read is not offered (fail closed).
import AppKit
import CoreServices
import Darwin
import Foundation
import ShellCore
import UniformTypeIdentifiers

public final class RecentFiles: @unchecked Sendable, CustomStringConvertible, CustomReflectable {   // vars under `lock`
    /// The Spotlight window, in days `[assumption]`.
    public static let days = 7
    /// Results read from Spotlight at most, a time and memory bound. The order is ours (`choose`), not Spotlight's.
    /// shortcut: over this many documents used in `days`, some recent ones can be missed; raise it or shorten `days`.
    public static let maxResults = 2000
    /// Files `lstat`ed at most per refresh, newest first, until `CompiledMenu.maxRecentItems` are offered.
    public static let maxChecked = 64
    /// Seconds between two refreshes at least `[assumption]`. The trigger is a HUD close, so this is no polling loop.
    public static let minInterval = 5.0  // was 30: a file opened just before the ring was missing for ~30 s
    /// The probe passes with at least this many files offered, no `lstat` denied, and the query within `maxQueryMS`
    /// `[assumption, both]`.
    public static let minOffered = 4
    public static let maxQueryMS = 1000
    /// The marker a pass writes, in Tacquin's folder.
    public static let markerName = "recent-probe.pass"

    /// What `lstat` said about one path.
    public enum Look: Equatable, Sendable {
        case mode(mode_t)
        /// EPERM or EACCES: macOS privacy (or permissions) refused the read.
        case denied
        /// Any other failure (deleted since Spotlight saw it, a path that cannot be resolved).
        case gone
    }

    /// One Spotlight result: its path, when it was last used (seconds since 2001), its content type.
    public struct Found: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        public let path: String
        public let used: Double
        public let type: String?
        public init(path: String, used: Double, type: String?) { self.path = path; self.used = used; self.type = type }
        public var description: String { "<recent file>" }
        public var debugDescription: String { description }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    /// What the ring shows for one offered file: its id, its name as Finder shows it, and its type's Finder icon.
    public struct Shown: @unchecked Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {   // CGImage never changes
        public let id: UInt64
        public let name: String
        public let icon: CGImage?
        public var description: String { "<recent file shown>" }
        public var debugDescription: String { description }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    /// What one refresh offers: the paths, most recent first, and how many were checked and denied.
    public struct Chosen: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        public let paths: [String]
        public let checked: Int
        public let denied: Int
        public var description: String { "<recent files: \(paths.count) offered, \(checked) checked, \(denied) denied>" }
        public var debugDescription: String { description }
        public var customMirror: Mirror { Mirror(self, children: ["offered": paths.count, "checked": checked, "denied": denied]) }
    }

    // MARK: Pure (selftested)

    /// Whether a file may be offered: a regular file (not a symlink, folder, bundle or device) with no execute bit, an
    /// absolute path with no `..` and no launcher extension, and a known content type that is no launcher type
    /// (VerbGuard's rules, so a file offered here is one `openFile` opens). Anything unreadable or unknown: no.
    public static func offered(path: String, type: String?, look: Look) -> Bool {
        guard case .mode(let m) = look, m & S_IFMT == S_IFREG, m & 0o111 == 0 else { return false }
        guard CompiledMenu.openFileProblem(path) == nil, let id = type, let t = UTType(id) else { return false }
        return !VerbGuard.fileTypeRefused(t)
    }

    /// Most recently used first (ties by path), each path once, `look` on at most `maxChecked`, up to
    /// `CompiledMenu.maxRecentItems` offered.
    public static func choose(_ found: [Found], look: (String) -> Look) -> Chosen {
        var seen = Set<String>(), paths: [String] = [], checked = 0, denied = 0
        let newest = found.filter { $0.used.isFinite }.sorted { $0.used != $1.used ? $0.used > $1.used : $0.path < $1.path }
        for f in newest where paths.count < CompiledMenu.maxRecentItems && checked < maxChecked {
            guard seen.insert(f.path).inserted else { continue }
            checked += 1
            let l = look(f.path)
            if l == .denied { denied += 1 }
            if offered(path: f.path, type: f.type, look: l) { paths.append(f.path) }
        }
        return Chosen(paths: paths, checked: checked, denied: denied)
    }

    public static func passes(offered: Int, denied: Int, queryMS: Int) -> Bool {
        offered >= minOffered && denied == 0 && queryMS <= maxQueryMS
    }

    /// "pass", or why not. No answer: "too_slow" once over `maxQueryMS` (`check` gave up), else "query_failed".
    static func resultCode(found: Int?, chosen: Chosen?, queryMS: Int) -> String {
        guard found != nil, let c = chosen else { return queryMS > maxQueryMS ? "too_slow" : "query_failed" }
        if c.denied > 0 { return "denied" }
        if c.paths.count < minOffered { return "too_few" }
        return queryMS > maxQueryMS ? "too_slow" : "pass"
    }

    /// The probe's verdict as one line, counts and codes only: `tacquin-recent-probe 1 pass found=N offered=N checked=N
    /// denied=N ms=N`, or `... fail <code> ...`. `found` nil: the query could not run.
    public static func resultLine(found: Int?, chosen: Chosen?, queryMS: Int) -> (pass: Bool, line: String) {
        let o = chosen?.paths.count ?? 0, d = chosen?.denied ?? 0
        let code = resultCode(found: found, chosen: chosen, queryMS: queryMS)
        let pass = code == "pass" && passes(offered: o, denied: d, queryMS: queryMS)
        let counts = "found=\(found ?? 0) offered=\(o) checked=\(chosen?.checked ?? 0) denied=\(d) ms=\(max(queryMS, 0))"
        return (pass, "tacquin-recent-probe 1 \(pass ? "pass" : "fail \(code)") \(counts)\n")
    }

    /// Whether `d` is exactly a pass line `resultLine` writes (newline included, so a cut file is no pass), and its
    /// numbers still pass. Anything else: no.
    public static func isPass(_ d: Data) -> Bool {
        guard d.count <= 200, let s = String(data: d, encoding: .utf8), s.hasSuffix("\n") else { return false }
        let t = s.dropLast().split(separator: " ", omittingEmptySubsequences: false)
        let keys = ["found", "offered", "checked", "denied", "ms"]
        guard t.count == 3 + keys.count, t[0] == "tacquin-recent-probe", t[1] == "1", t[2] == "pass" else { return false }
        var v: [String: Int] = [:]
        for (k, tok) in zip(keys, t.dropFirst(3)) {
            let digits = tok.dropFirst(k.count + 1)
            guard tok.hasPrefix(k + "="), (1...9).contains(digits.count), digits.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
                  let n = Int(digits) else { return false }
            v[k] = n
        }
        return passes(offered: v["offered"] ?? 0, denied: v["denied"] ?? 1, queryMS: v["ms"] ?? Int.max)
    }

    /// The probe's printed lines: counts and timings only.
    public static func report(found: Int?, chosen: Chosen?, queryMS: Int, checkMS: Int) -> (pass: Bool, lines: [String], line: String) {
        let (pass, line) = resultLine(found: found, chosen: chosen, queryMS: queryMS)
        var lines = ["recent files probe (docs/19 D3): counts and timings only, never a file name or a path"]
        if let n = found {
            lines.append("  Spotlight: \(n) documents used in the last \(days) days under your home folder (query \(queryMS) ms)")
        } else {
            lines.append("  Spotlight: \(queryMS > maxQueryMS ? "no answer within \(queryMS) ms" : "the query could not run")")
        }
        if let c = chosen {
            lines.append("  offered after the launcher filter: \(c.paths.count) (of \(c.checked) checked, \(checkMS) ms); "
                         + "\(c.denied) refused by macOS privacy")
        }
        lines.append("  result: \(line.dropLast())")
        lines.append("  pass needs: at least \(minOffered) offered, none refused, query within \(maxQueryMS) ms")
        lines.append("  This ran with this terminal's permissions; Tacquin.app has its own, so a pass here does not prove the app.")
        lines.append("  Write down any macOS prompt you saw while it ran (its words and buttons).")
        return (pass, lines, line)
    }

    // MARK: The gate

    public static func markerPath(_ directory: URL) -> String { directory.appendingPathComponent(markerName).path }

    /// Whether the switch or `tacquin probe recent` recorded a pass: the marker reads through MenuStore's checks (no symlink, a regular
    /// file owned by this user, not writable by group or others, small) and is exactly a pass line. Read-only.
    public static func probePassed(directory: URL = MenuStore.defaultDirectory) -> Bool {
        guard case .success(let d) = MenuStore.read(markerPath(directory)) else { return false }
        return isPass(d)
    }

    /// The one write (the probe's and the switch's): on a pass, `line` to the marker (0600, never through a symlink); on a fail, the marker is
    /// removed, so an earlier pass never outlives a later failing probe. Returns what it did, in plain words.
    public static func record(_ line: String, pass: Bool, directory: URL) -> String {
        let path = markerPath(directory)
        guard pass else {
            if unlink(path) == 0 { return "  recorded: removed the earlier pass; recent nodes stay disabled" }
            return errno == ENOENT ? "  recorded: nothing (no pass); recent nodes stay disabled"
                : "  recorded: could not remove the earlier pass (errno \(errno)); delete \(markerName) in Tacquin's folder"
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return "  recorded: could not write the pass (errno \(errno)); recent nodes stay disabled" }
        defer { close(fd) }
        let bytes = Array(line.utf8)
        guard fchmod(fd, 0o600) == 0, write(fd, bytes, bytes.count) == bytes.count else {
            return "  recorded: the pass was not written whole; recent nodes stay disabled"
        }
        return "  recorded: pass (\(markerName), 0600). Quit and start Tacquin again: recent nodes then load enabled."
    }

    // MARK: The OS reads

    /// One Spotlight query on the caller's thread (synchronous). nil: it could not run. Never Main in the app.
    public static func query() -> [Found]? {
        let text = "kMDItemLastUsedDate >= $time.today(-\(days)) && kMDItemContentTypeTree == \"public.content\""
        guard let q = MDQueryCreate(kCFAllocatorDefault, text as CFString, nil, nil) else { return nil }
        MDQuerySetSearchScope(q, [kMDQueryScopeHome] as CFArray, 0)
        MDQuerySetMaxCount(q, maxResults)
        guard MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return nil }
        var out: [Found] = []
        for i in 0..<MDQueryGetResultCount(q) {
            guard let raw = MDQueryGetResultAtIndex(q, i) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
                  let used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date else { continue }
            out.append(Found(path: path, used: used.timeIntervalSinceReferenceDate,
                             type: MDItemCopyAttribute(item, kMDItemContentType) as? String))
        }
        return out
    }

    /// `lstat`, never following a link. Metadata only: the file is not opened.
    public static func look(_ path: String) -> Look {
        var st = stat()
        if lstat(path, &st) == 0 { return .mode(st.st_mode) }
        return errno == EPERM || errno == EACCES ? .denied : .gone
    }

    /// A file's name as Finder shows it (its extension hidden if the owner hides it). Metadata only.
    public static func displayName(_ path: String) -> String { FileManager.default.displayName(atPath: path) }

    /// The Finder icon of a content type, 30 pt at 2x unless `side` says otherwise, drawn here so Main only copies pixels. By type and not by file: a
    /// file's own icon would mean reading the file (a custom icon lives inside it).
    public static func icon(_ type: String?, side: Int = 60) -> CGImage? {
        guard let t = type.flatMap({ UTType($0) }),
              let g = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }   // per thread
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
        NSWorkspace.shared.icon(for: t).draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        return g.makeImage()
    }

    // MARK: Files & Folders (owner's instruction, 2026-11-18)

    /// The home folders macOS guards one by one (Privacy & Security ▸ Files & Folders), as (log key, folder name).
    /// Spotlight leaves their files out of an app's results until it has the grant (Tacquin.app found 0, the terminal 34).
    public static let guardedFolders = [("desktop", "Desktop"), ("documents", "Documents"), ("downloads", "Downloads")]

    /// One open's result for the log: "ok", "denied" (EPERM or EACCES: macOS privacy, or permissions, refused it) or
    /// "other" (any other failure: missing, not a folder).
    public static func accessCode(fd: Int32, errno e: Int32) -> String {
        fd >= 0 ? "ok" : (e == EPERM || e == EACCES ? "denied" : "other")
    }

    /// Opens each guarded folder under `home` once and closes it: the open is the read macOS checks (`stat` is not), so
    /// the first one raises "Tacquin would like to access files in your … folder" for the app (a terminal run asks for the
    /// terminal). No entry, name or count is read. Codes only, by log key; fails open (any error is "other").
    /// shortcut: the open as the trigger rests on reports (open and readdir refused, stat allowed), not on a live run; if
    /// no prompt appears and the log reads ok before any grant, read one entry (readdir) and drop it unread.
    public static func folderAccess(home: String = NSHomeDirectory()) -> [String: String] {
        var out: [String: String] = [:]
        for (key, name) in guardedFolders {
            let fd = open(home + "/" + name, O_RDONLY | O_DIRECTORY | O_CLOEXEC), e = errno
            out[key] = accessCode(fd: fd, errno: e)
            if fd >= 0 { close(fd) }
        }
        return out
    }

    /// The status item's line when macOS refused a folder; nil when none was refused.
    public static func accessProblem(_ codes: [String: String]) -> String? {
        let denied = deniedFolders(codes)
        return denied.isEmpty ? nil : "Recent files: allow \(denied) in \(filesAndFolders)"
    }

    public static let filesAndFolders = "System Settings ▸ Privacy & Security ▸ Files & Folders"
    /// The folders macOS refused, by name, in `guardedFolders`' order; "" when none.
    static func deniedFolders(_ codes: [String: String]) -> String {
        guardedFolders.filter { codes[$0.0] == "denied" }.map { $0.1 }.joined(separator: ", ")
    }

    /// `tacquin probe recent`, owner-run: the reader's own query and filter once (`check`, so at most `checkLimit`), then `record`.
    public static func probe(directory: URL = MenuStore.defaultDirectory) -> [String] {
        let c = check()
        let r = report(found: c.found, chosen: c.chosen, queryMS: c.queryMS, checkMS: c.checkMS)
        return r.lines + [record(r.line, pass: r.pass, directory: directory)]
    }

    // MARK: The check and the switch (status item, 2026-12-25)

    /// Seconds the check waits for Spotlight, which can hang (a synchronous query has no timeout of its own).
    public static let checkLimit = 10.0

    public struct Check: Sendable {
        /// Documents found; nil: the query could not run, or gave no answer in time (`queryMS` tells which, `resultCode`).
        public let found: Int?
        public let chosen: Chosen?
        public let queryMS: Int
        public let checkMS: Int
    }

    /// One search at a time in this process: a stuck one keeps the slot, so trying again never piles up threads.
    private static let slot = DispatchSemaphore(value: 1)

    /// The query and the filter once, for `tacquin probe recent` and the switch. Blocks its caller for at most `limit`
    /// seconds (never Main in the app); a search that is stuck stays behind on its own thread and its answer is dropped.
    public static func check(limit: Double = checkLimit, read: @escaping @Sendable () -> [Found]? = { query() },
                             inspect: @escaping @Sendable (String) -> Look = { look($0) }) -> Check {
        final class Box: @unchecked Sendable { var out: Check? }   // written before `done` is signalled, read after
        let box = Box(), done = DispatchSemaphore(value: 0), until = DispatchTime.now() + limit
        let gaveUp = Check(found: nil, chosen: nil, queryMS: max(Int(limit * 1000), maxQueryMS + 1), checkMS: 0)   // always reads as too slow
        guard slot.wait(timeout: until) == .success else { return gaveUp }
        DispatchQueue.global(qos: .utility).async {
            let t0 = MachClock.now()
            let found = read()
            let t1 = MachClock.now()
            let chosen = found.map { choose($0, look: inspect) }
            box.out = Check(found: found?.count, chosen: chosen, queryMS: Int((t1 - t0) * 1000), checkMS: Int((MachClock.now() - t1) * 1000))
            slot.signal()
            done.signal()
        }
        guard done.wait(timeout: until) == .success, let out = box.out else { return gaveUp }
        return out
    }

    /// What switching on did: codes and counts only, never a name or a path.
    public struct Switched: Sendable {
        public let on: Bool
        /// `resultCode`'s, or "not_saved".
        public let code: String
        /// `folderAccess`'s codes.
        public let access: [String: String]
        /// The status item's line when it stays off (`offReason`).
        public let problem: String?
    }

    /// Why the switch stays off, in plain words; nil for a pass. A refused folder is named before a low count (Spotlight
    /// leaves its files out), but a slow or failed search is not blamed on it.
    public static func offReason(code: String, offered: Int, access: [String: String]) -> String? {
        let why: String
        switch code {
        case "pass": return nil
        case "too_few", "denied":
            let folders = deniedFolders(access)
            if !folders.isEmpty {
                why = "allow \(folders) in \(filesAndFolders), then switch it on again"
            } else if code == "denied" {
                why = "macOS refused a recent file. Allow Tacquin in \(filesAndFolders), then switch it on again"
            } else {
                why = "only \(offered) recent document\(offered == 1 ? "" : "s") found, it needs \(minOffered). Use a few more, then switch it on again"
            }
        case "too_slow": why = "Spotlight took too long to answer. Try again later"
        case "not_saved": why = "Tacquin could not save the switch in its folder"
        default: why = "the Spotlight search could not run. Try again later"
        }
        return "Recent files stays off: \(why)"
    }

    /// The status item's switch, on, for a reader that is not in use yet. On the reader's queue, never Main (a folder's
    /// open waits on its prompt): the three folders first, so the search sees the files the answer allows, then `check`,
    /// then the marker (a fail removes it), read back as the next launch will. `done` there, once.
    public func switchOn(directory: URL = MenuStore.defaultDirectory, home: String = NSHomeDirectory(), limit: Double = checkLimit,
                         done: @escaping @Sendable (Switched) -> Void) {
        queue.async { [self] in
            let access = RecentFiles.folderAccess(home: home)
            let c = RecentFiles.check(limit: limit, read: read, inspect: inspect)
            let r = RecentFiles.resultLine(found: c.found, chosen: c.chosen, queryMS: c.queryMS)
            _ = RecentFiles.record(r.line, pass: r.pass, directory: directory)
            let code = r.pass && !RecentFiles.probePassed(directory: directory) ? "not_saved"
                : RecentFiles.resultCode(found: c.found, chosen: c.chosen, queryMS: c.queryMS)
            done(Switched(on: code == "pass", code: code, access: access,
                          problem: RecentFiles.offReason(code: code, offered: c.chosen?.paths.count ?? 0, access: access)))
        }
    }

    /// The switch, off: removes the marker, so it stays off at the next launch. nil, or the status item's line when it
    /// could not. The caller also `stop()`s its reader.
    public static func switchOff(directory: URL = MenuStore.defaultDirectory) -> String? {
        unlink(markerPath(directory)) == 0 || errno == ENOENT ? nil
            : "Recent files is off, but comes back at the next start: delete \(markerName) in Tacquin's folder"
    }

    /// For good, any thread: forgets every path, searches no more, and a search already running sends nothing.
    public func stop() {
        lock.withLock {
            stopped = true
            paths = [:]
        }
    }

    // MARK: The reader (in use only while the switch is on)

    /// Ids issued in the last few refreshes stay resolvable: the snapshot the reducer shows can be one or two refreshes
    /// behind (held while open). shortcut: 32 ids, four refreshes of 8; keep them per snapshot if a fire is ever refused.
    static let keptIDs: UInt64 = 32

    private let queue = DispatchQueue(label: "tacquin.recent", qos: .utility)
    private let lock = NSLock()
    private let onChange: @Sendable ([UInt64]) -> Void
    private let onShown: (@Sendable ([Shown]) -> Void)?
    private let note: @Sendable (_ ran: Bool, _ found: Int, _ offered: Int, _ checked: Int, _ denied: Int, _ newestAge: Int) -> Void
    private let now: @Sendable () -> Double
    private let read: @Sendable () -> [Found]?
    private let inspect: @Sendable (String) -> Look
    private var paths: [UInt64: String] = [:]
    private var nextID: UInt64 = 1
    private var busy = false
    private var stopped = false
    private var last = -Double.infinity

    /// `onChange` runs on the reader's queue with the new ids, most recent first. `onShown`, when given, runs there too with
    /// the same ids and what the ring shows for each (App hops to Main once and gives the HUD the names and the reducer the
    /// ids); names and icons are read only for it. `read` and `inspect` are Spotlight and lstat; the selftest passes fakes.
    public init(now: @escaping @Sendable () -> Double = { MachClock.now() },
                read: @escaping @Sendable () -> [Found]? = { RecentFiles.query() },
                inspect: @escaping @Sendable (String) -> Look = { RecentFiles.look($0) },
                note: @escaping @Sendable (Bool, Int, Int, Int, Int, Int) -> Void = { _, _, _, _, _, _ in },
                onShown: (@Sendable ([Shown]) -> Void)? = nil,
                onChange: @escaping @Sendable ([UInt64]) -> Void = { _ in }) {
        self.now = now; self.read = read; self.inspect = inspect; self.onChange = onChange; self.onShown = onShown; self.note = note
    }

    /// Any thread: at launch and after each HUD close. Skipped while a query runs or within `minInterval` of the last.
    /// A query that fails keeps the snapshot.
    public func refresh() {
        let t = now()
        guard lock.withLock({ () -> Bool in
            guard !stopped, !busy, t - last >= RecentFiles.minInterval else { return false }
            busy = true
            last = t
            return true
        }) else { return }
        queue.async { [self] in
            let found = read()
            let chosen = found.map { RecentFiles.choose($0, look: inspect) }
            // Seconds since the newest document's last-used date as Spotlight reports it (-1: none): tells Spotlight lag from Tacquin lag. A number only.
            let age = found?.map(\.used).max().map { Int(Date().timeIntervalSinceReferenceDate - $0) } ?? -1
            note(found != nil, found?.count ?? 0, chosen?.paths.count ?? 0, chosen?.checked ?? 0, chosen?.denied ?? 0, age)  // counts only
            let ids = lock.withLock { () -> [UInt64]? in
                busy = false
                guard !stopped, let c = chosen else { return nil }
                let ids = c.paths.map { p -> UInt64 in defer { nextID += 1 }; paths[nextID] = p; return nextID }
                paths = paths.filter { $0.key + RecentFiles.keptIDs >= nextID }
                return ids
            }
            guard let ids, let chosen else { return }
            onChange(ids)
            guard let onShown else { return }
            let types = Dictionary((found ?? []).map { ($0.path, $0.type) }, uniquingKeysWith: { a, _ in a })
            var icons: [String?: CGImage?] = [:]            // one per type
            onShown(zip(ids, chosen.paths).map { id, path in
                let type = types[path] ?? nil
                let icon = icons[type] ?? RecentFiles.icon(type)
                icons[type] = icon
                return Shown(id: id, name: RecentFiles.displayName(path), icon: icon)
            })
        }
    }

    /// At launch, before the first `refresh`, and again after a refusal (App): `folderAccess` on this reader's queue, never
    /// Main (an open may wait on the prompt, and the query queued behind it then sees the answer), then `done` there with
    /// the codes.
    public func requestFolderAccess(_ done: @escaping @Sendable ([String: String]) -> Void) {
        queue.async { done(RecentFiles.folderAccess()) }
    }

    /// Main: the path of an id this reader issued and still keeps; nil once it is gone (nothing opens).
    public func path(_ id: UInt64) -> String? { lock.withLock { paths[id] } }

    public var description: String { "<recent files reader>" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}
