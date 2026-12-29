// Platform — what the drop ring (ShellCore/DropRing) and the shelf (ShellCore/Shelf) read and do. The drag pasteboard, never the clipboard. Files are moved with
// one rename that fails if the name is taken and cannot leave the volume, or copied by FileManager, which fails on a taken name too
// (a dangling link included): nothing is ever replaced, merged, followed or deleted, and a copied item's original stays.
// OWNER ONLY at run time: it moves the user's files and opens apps. The selftest calls `put` and `places` on its own temp folders.
import AppKit
import Darwin
import ShellCore
import UniformTypeIdentifiers

public enum DragBoard {
    private static var board: NSPasteboard { NSPasteboard(name: .drag) }
    public static var count: Int { board.changeCount }
    public static var types: [String] { board.types?.map(\.rawValue) ?? [] }
    /// Real files only: a promise (Mail, Photos) has no file yet.
    public static func files() -> [URL] {
        let found = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [NSURL] ?? []
        return found.compactMap(\.filePathURL)
    }
}

public enum FileDrop {
    // MARK: Looking (off Main: a file may be on a slow disk)

    public struct Look: Sendable {
        public let folders: [DropPlace], opening: [[DropApp]], defaults: [DropApp]
    }

    public static func look(_ files: [URL]) -> Look {
        let home = [("Desktop", FileManager.SearchPathDirectory.desktopDirectory, "menubar.dock.rectangle"), ("Documents", .documentDirectory, "doc.text"),
                    ("Downloads", .downloadsDirectory, "arrow.down.circle")].compactMap { name, dir, symbol in
            FileManager.default.urls(for: dir, in: .userDomainMask).first.map { (name, $0.path, symbol) }
        }
        var kinds = Set<String>(), opening: [[DropApp]] = [], defaults: [DropApp] = []
        for f in files {
            let kind = (try? f.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier ?? f.pathExtension
            guard kinds.insert(kind).inserted else { continue }
            opening.append(NSWorkspace.shared.urlsForApplications(toOpen: f).map(app))
            if let d = NSWorkspace.shared.urlForApplication(toOpen: f) { defaults.append(app(d)) }
        }
        return Look(folders: places(files.map(\.path), home), opening: opening, defaults: defaults)
    }

    private static func app(_ url: URL) -> DropApp {
        DropApp(id: Bundle(url: url)?.bundleIdentifier ?? url.path, name: url.deletingPathExtension().lastPathComponent, path: url.path)
    }

    /// The folders that are there, as (name, path, symbol), against where the files are now.
    public static func places(_ files: [String], _ folders: [(String, String, String)]) -> [DropPlace] {
        let volumes = files.map { FileID($0, follow: false)?.volume }, parents = files.map { FileID(parent($0)) }
        return folders.compactMap { name, path, symbol in
            guard let id = FileID(path), id.isFolder else { return nil }
            return DropPlace(name: name, path: path, symbol: symbol, sameVolume: volumes.allSatisfy { $0 == id.volume }, holdsAll: parents.allSatisfy { $0 == id })
        }
    }

    // MARK: Folders (off Main)

    /// A rename that never replaces: 0, or its errno.
    public static func renameExclusive(_ from: String, _ to: String) -> Int32 { renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno }

    /// Puts each file into `folder`, in order, each on its own: one that fails stays where it is and undoes nothing. `move`: rename
    /// it there; `copy`: copying is allowed, for a file on another volume (or for all of them when not moving).
    public static func put(_ files: [String], into folder: String, move: Bool, copy: Bool,
                           rename: (String, String) -> Int32 = renameExclusive) -> DropTally {
        var t = DropTally()
        for f in files { put(f, into: folder, move: move, copy: copy, rename: rename, &t) }
        return t
    }

    private static func put(_ file: String, into folder: String, move: Bool, copy: Bool, rename: (String, String) -> Int32, _ t: inout DropTally) {
        guard let me = FileID(file, follow: false), let there = FileID(folder), there.isFolder, !isInside(folder, me) else { t.failed += 1; return }
        guard FileID(parent(file)) != there else { t.already += 1; return }
        let name = (file as NSString).lastPathComponent
        let plain = me.isFolder && (try? URL(fileURLWithPath: file).resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
        var moving = move
        for n in 1...DropName.tries {
            let to = (folder as NSString).appendingPathComponent(DropName.numbered(name, n, folder: plain))
            if moving {
                let e = rename(file, to)
                if e == 0 { t.moved += 1; return }
                if e == EEXIST { continue }
                // Another volume, or one that cannot rename without the risk of replacing: a copy, if the source allows one.
                guard e == EXDEV || e == ENOTSUP else { t.denied = t.denied || e == EPERM || e == EACCES; break }
                moving = false
            }
            guard copy else { break }
            do {
                try FileManager.default.copyItem(atPath: file, toPath: to)
                t.copied += 1
                return
            } catch {
                if isTaken(error, to) { continue }
                let code = (error as? CocoaError)?.code
                t.denied = t.denied || code == .fileReadNoPermission || code == .fileWriteNoPermission
                break
            }
        }
        t.failed += 1
    }

    /// The name itself is taken. Two names inside a folder can clash too (README and readme, from a disk that tells them apart): then
    /// the next name would clash again, and each try would leave another half copy.
    public static func isTaken(_ e: Error, _ to: String) -> Bool {
        (e as? CocoaError)?.code == .fileWriteFileExists && (e as NSError).userInfo["NSDestinationFilePath"] as? String == to
    }

    private static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// Whether `folder` is `me` or lies in it, whatever the paths are spelled like.
    private static func isInside(_ folder: String, _ me: FileID) -> Bool {
        guard let real = realpath(folder, nil) else { return true }
        defer { free(real) }
        var p = String(cString: real)
        while true {
            if FileID(p) == me { return true }
            if p == "/" { return false }
            p = parent(p)
        }
    }

    /// One file on disk, however its path is spelled.
    struct FileID: Equatable {
        let volume: dev_t, number: ino_t, isFolder: Bool
        init?(_ path: String, follow: Bool = true) {
            var s = stat()
            guard (follow ? stat(path, &s) : lstat(path, &s)) == 0 else { return nil }
            (volume, number, isFolder) = (s.st_dev, s.st_ino, s.st_mode & S_IFMT == S_IFDIR)
        }
    }

    // MARK: Apps and AirDrop

    @MainActor public static func open(_ files: [URL], app path: String, done: @escaping @MainActor (Bool) -> Void) {
        NSWorkspace.shared.open(files, withApplicationAt: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration()) { _, err in
            let ok = err == nil                      // no text: macOS's can name the file
            DispatchQueue.main.async { MainActor.assumeIsolated { done(ok) } }
        }
    }

    /// AirDrop, if it can send these.
    @MainActor public static func airDrop(_ files: [URL]) -> NSSharingService? {
        NSSharingService(named: .sendViaAirDrop).flatMap { $0.canPerform(withItems: files) ? $0 : nil }
    }
}

/// The shelf's files, off Main as the rest: found again when they are used, never read, copied or touched.
public enum FileShelf {
    /// What a drag of one takes along.
    public struct Look: @unchecked Sendable {   // CGImage never changes
        public let file: ShelfFile, url: URL, icon: CGImage?
    }

    /// nil: nothing is there. CoreFoundation's own call: NSURL's comes back to Swift as a plain path, which a rename breaks.
    public static func file(_ path: String) -> ShelfFile? {
        guard FileDrop.FileID(path, follow: false) != nil else { return nil }
        let ref = CFURLCreateFileReferenceURL(nil, URL(fileURLWithPath: path) as CFURL, nil)?.takeRetainedValue()
        return ShelfFile(id: ref.map { CFURLGetString($0) as String } ?? path, path: path)
    }

    /// The file as it is now, renamed or moved on its volume; else what stands where it was, since many apps save by writing a new file
    /// in the old one's place. nil: gone, or thrown away since.
    public static func now(_ f: ShelfFile) -> ShelfFile? {
        let ref = f.id.hasPrefix("file:") ? CFURLCreateWithString(nil, f.id as CFString, nil) : nil
        let found = ref.flatMap { CFURLCreateFilePathURL(nil, $0, nil)?.takeRetainedValue() as URL? }?.path
        return [found, f.path].lazy.compactMap { $0 }.filter { !isTrashed($0) || isTrashed(f.path) }.compactMap(file).first
    }

    private static func isTrashed(_ path: String) -> Bool { path.split(separator: "/").contains { $0 == ".Trash" || $0 == ".Trashes" } }

    public static func look(_ files: [ShelfFile]) -> [Look] {
        var icons: [String?: CGImage?] = [:]            // one per type
        return files.map { f in
            let url = URL(fileURLWithPath: f.path), type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier
            let icon = icons[type] ?? RecentFiles.icon(type, side: 128) ?? RecentFiles.icon("public.data", side: 128)
            icons[type] = icon
            return Look(file: f, url: url, icon: icon)
        }
    }
}
