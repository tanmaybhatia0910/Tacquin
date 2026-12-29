// ConfigCore — the config app's only file I/O (docs/18 §3 "Atomic writes", §6 "Writes"; D16). It reads menu.json with
// Tacquin's own refusals and saves it atomically. WRITES, in menu.json's folder: menu.json,
// menu.json.bak (one rolling copy of the file being replaced, docs/18 §3's name), and a temporary `.<name>.<pid>.tmp`
// renamed over one of them; it creates the folder (0700) when it is missing. Outside it: only an export, where the person
// said, by way of the same kind of temporary file. It also reads a file the person chose to import. It never deletes or moves menu.json away,
// never follows a symbolic link, and writes nothing Tacquin would reject (`Verdict.savable`, checked here, not by callers).
import Darwin
import Foundation

public enum MenuDisk {
    /// Tacquin's path (Platform `MenuStore.defaultDirectory` + menu.json).
    public static func defaultPath(home: String) -> String { home + "/Library/Application Support/Tacquin/menu.json" }
    public static func backupPath(_ path: String) -> String { path + ".bak" }

    /// The bytes, or nil when there is no file. Refused as Tacquin refuses it: a symbolic link, not a regular file, not
    /// owned by this user, over 256 KB. A file writable by group or others is read (Save writes it back 0600).
    /// `anyOwner`: for a file to import, which may come off a stick or from another account; what it holds is judged, and written anew as this user's.
    public static func read(_ path: String, anyOwner: Bool = false) -> Result<Data?, Refusal> {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            let e = errno
            if e == ENOENT { return .success(nil) }
            return .failure(Refusal([e == ELOOP ? "the file is a symbolic link (refused)" : "cannot read the file (\(String(cString: strerror(e))))"]))
        }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0 else { return .failure(Refusal(["cannot read the file"])) }
        guard st.st_mode & S_IFMT == S_IFREG else { return .failure(Refusal(["not a regular file"])) }
        guard anyOwner || st.st_uid == getuid() else { return .failure(Refusal(["the file is not owned by you"])) }
        let d: Data
        do { d = try h.read(upToCount: Verdict.maxBytes + 1) ?? Data() } catch { return .failure(Refusal(["cannot read the file"])) }
        guard d.count <= Verdict.maxBytes else { return .failure(Refusal(["the file is over \(Verdict.maxBytes / 1024) KB"])) }
        return .success(d)
    }

    /// Tests only (`failAt`): the step at which a save fails, as if its system call had.
    public enum Step: CaseIterable, Sendable {
        case backup, create, write, sync, rename
    }

    public enum SaveRefusal: Error, Equatable, Sendable {
        /// Tacquin would reject the bytes, or disable a node for a placement breach. Nothing was written.
        case invalid([String])
        /// menu.json is not the file that was loaded (a hand edit, another editor). Nothing was written.
        case changedOnDisk
        /// A step failed. menu.json is as it was.
        case failed(String)
    }

    static let changed = "menu.json changed on disk"

    /// Writes `doc.bytes` to `path` when Tacquin would accept them, and only if the file on disk is still `expecting` (nil:
    /// there was none). `force` skips that comparison (the owner chose to overwrite; the file on disk still goes to the
    /// backup first). Order: verdict; compare; folder; backup copy; temp file, 0600, every byte, fsync; compare again;
    /// rename over menu.json; fsync the folder. Any failure leaves menu.json untouched and removes the temp file.
    /// `backup` false (never with `force`): keep the copy there is. The app saves every change, and a copy of each would
    /// leave nothing of the file as it was before the session.
    /// Returns the bytes now on disk.
    public static func save(_ doc: MenuDoc, to path: String, expecting: Data?, force: Bool = false, backup: Bool = true,
                            failAt: Step? = nil) -> Result<Data, SaveRefusal> {
        // A relative path would put the temp file and the folder check in the wrong place (or at /).
        guard path.hasPrefix("/") else { return .failure(.failed("the path \(path) is not absolute")) }
        let v = doc.verdict
        guard v.savable else { return .failure(.invalid(v.loads ? v.placement.map(\.text) : v.rejected)) }
        let old: Data?
        switch read(path) {
        case .failure(let r): return .failure(.failed(r.text))
        case .success(let d): old = d
        }
        if !force, old != expecting { return .failure(.changedOnDisk) }
        let dir = (path as NSString).deletingLastPathComponent
        if mkdir(dir, 0o700) != 0, errno != EEXIST { return .failure(.failed("cannot create the folder \(dir)")) }
        if let old, backup || force, let why = write(old, to: backupPath(path), fail: failAt == .backup ? .create : nil, check: { nil }) {
            return .failure(.failed("backup: \(why)"))
        }
        let why = write(doc.bytes, to: path, fail: failAt, check: {
            guard !force else { return nil }
            guard case .success(let now) = read(path), now == old else { return changed }
            return nil
        })
        switch why {
        case nil: return .success(doc.bytes)
        case changed?: return .failure(.changedOnDisk)
        case let w?: return .failure(.failed(w))
        }
    }

    /// `doc` as a file of its own at `dest`, whole or not at all, 0600; the save panel has asked about a file that is there. nil on success;
    /// otherwise why, in plain words, and what was there is as it was. Refused in the folder of menu.json (`path`): over that one it would pass by
    /// `save`'s backup and its changed-on-disk check, and what is there goes when Tacquin is taken off a Mac.
    public static func export(_ doc: MenuDoc, to dest: String, menu path: String, failAt: Step? = nil) -> String? {
        var there = stat(), own = stat()
        if stat((dest as NSString).deletingLastPathComponent, &there) == 0, stat((path as NSString).deletingLastPathComponent, &own) == 0,
           there.st_dev == own.st_dev, there.st_ino == own.st_ino { return Simple.exportOwnFolder }
        // Opening the Desktop itself, for the fsync, may make macOS ask for access to all of it.
        return write(doc.bytes, to: dest, fail: failAt, syncFolder: false, check: { nil }) == nil ? nil : Simple.exportFailed
    }

    /// The menus in a file the person chose to import, or why not in plain words: `read`'s refusals but the owner, then `MenuDoc.open` (which
    /// migrates schema 1), then Tacquin's validator, also on the bytes a save would write. Approvals stay behind (docs/18 §6).
    public static func menus(in path: String, home: String) -> Result<MenuDoc, Refusal> {
        func no(_ why: String) -> Result<MenuDoc, Refusal> { .failure(Refusal([why])) }
        func large(_ r: String) -> Bool { r.hasPrefix("the file is over") }
        let bytes: Data
        switch read(path, anyOwner: true) {
        case .failure(let r):
            return no(large(r.text) ? Simple.importTooLarge : r.text.contains("symbolic link") || r.text.contains("not a regular file") ? Simple.importLink : Simple.importUnreadable)
        case .success(nil): return no(Simple.importUnreadable)
        case .success(let d?): bytes = d
        }
        switch MenuDoc.open(bytes, home: home) {
        case .failure(let r): return no(r.text.contains(MenuDoc.newer) ? Simple.importNewer : Simple.importOther)
        case .success(let opened):
            let doc = MenuDoc(json: opened.json.withoutApprovals, home: home)
            for v in [doc.verdict, doc.stamped().verdict] where !v.savable { return no(v.rejected.contains(where: large) ? Simple.importTooLarge : Simple.importMistake) }
            return .success(doc)
        }
    }

    /// The menus an import is about to replace, kept beside menu.json under a name of their own, never written over: menu.json.bak goes on to hold
    /// later ones, and Undo ends with the app. Returns its path; nil: not kept.
    public static func keep(_ data: Data, beside path: String, now: Date = Date()) -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let base = (path as NSString).deletingLastPathComponent + "/menu.before-import-" + f.string(from: now)
        let free = (1...99).lazy.map { base + ($0 == 1 ? "" : "-\($0)") + ".json" }.first { var s = stat(); return lstat($0, &s) != 0 }
        return free.flatMap { write(data, to: $0, fail: nil, check: { nil }) == nil ? $0 : nil }
    }

    /// A temp file next to `dest` (O_EXCL, O_NOFOLLOW, 0600 set explicitly), every byte, fsync, `check`, then rename(2)
    /// over `dest` and an fsync of the folder. nil on success; otherwise why, with the temp file removed and `dest` as it was.
    static func write(_ data: Data, to dest: String, fail: Step?, syncFolder: Bool = true, check: () -> String?) -> String? {
        let dir = (dest as NSString).deletingLastPathComponent
        let tmp = dir + "/." + (dest as NSString).lastPathComponent + ".\(getpid()).tmp"
        unlink(tmp)  // a stale temp from a crashed run with a reused pid would block O_EXCL
        let fd = fail == .create ? -1 : open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return "cannot create a temporary file" }
        var ok = fchmod(fd, 0o600) == 0
        if ok {
            let n = fail == .write ? data.count / 2 : data.count  // tests: a write cut short
            ok = data.withUnsafeBytes { writeAll(fd, $0, n) } && fail != .write
        }
        ok = ok && fail != .sync && fsync(fd) == 0
        close(fd)
        var why: String? = ok ? check() : "cannot write the temporary file"
        if why == nil, fail == .rename || rename(tmp, dest) != 0 { why = "cannot replace \((dest as NSString).lastPathComponent)" }
        if let why {
            unlink(tmp)
            return why
        }
        let d = syncFolder ? open(dir, O_RDONLY | O_CLOEXEC) : -1
        if d >= 0 { fsync(d); close(d) }
        return nil
    }

    static func writeAll(_ fd: Int32, _ buf: UnsafeRawBufferPointer, _ n: Int) -> Bool {
        var off = 0
        while off < n {
            let w = Darwin.write(fd, buf.baseAddress! + off, n - off)
            if w < 0, errno == EINTR { continue }
            guard w > 0 else { return false }
            off += w
        }
        return true
    }
}
