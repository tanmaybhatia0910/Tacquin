// Platform — the facts the object-verb guard needs (moved from the throwaway r17probe's QuitGuard, slice 0). The
// rules themselves are ObjectModel.VerbRules (pure, selftested). READ-ONLY: sysctl for the parent chain, the
// environment, NSRunningApplication lookups; for openURL and openFile (docs/18 M5), URL parsing and file metadata
// (realpath, lstat, resource values). Nothing here opens, runs or writes anything.
import AppKit
import Darwin
import ObjectModel
import ShellCore
import UniformTypeIdentifiers

public enum VerbGuard {
    /// Bundle ids the environment says belong to this process's terminal.
    public static func terminalBundleIDs() -> Set<String> {
        VerbRules.terminalBundleIDs(environment: ProcessInfo.processInfo.environment)
    }

    public static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// This process's parent, grandparent, ... up to launchd (pid 1, included).
    public static func ancestors() -> [pid_t] {
        var out: [pid_t] = []
        var p = getppid()
        while p > 0 && !out.contains(p) && out.count < 64 {
            out.append(p)
            if p == 1 { break }
            guard let next = parentPID(of: p) else { break }
            p = next
        }
        return out
    }

    @MainActor
    public static func environment() -> GuardEnvironment {
        let anc = ancestors()
        return GuardEnvironment(ownPID: getpid(), ancestorPIDs: anc,
                                ancestorBundleIDs: Set(anc.compactMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }),
                                terminalBundleIDs: terminalBundleIDs())
    }

    /// The process at `identity.pid` now, and nil or the reason `verb` is refused on it.
    @MainActor
    public static func check(_ verb: ObjectVerb, _ identity: AppIdentity) -> (app: NSRunningApplication?, refusal: String?) {
        let app = NSRunningApplication(processIdentifier: identity.pid)
        let facts = app.map(AppReader.facts)
        let instances = identity.bundleID.map { b in
            NSRunningApplication.runningApplications(withBundleIdentifier: b).filter { !$0.isTerminated }.count
        } ?? 0
        let env = verb == .quit ? environment() : GuardEnvironment(ownPID: getpid())
        return (app, VerbRules.refusal(verb, identity: identity, target: facts, instances: instances, env: env))
    }

    // MARK: openURL and openFile (docs/18 §2, M5): each argument is checked again at execution, not only at load.

    /// An http or https URL with a host (the load rule, `CompiledMenu.webURLProblem`, then Foundation's parse), or nil.
    public static func webURL(_ s: String) -> URL? {
        guard s.utf8.count <= CompiledMenu.maxURLLength, CompiledMenu.webURLProblem(s) == nil, let u = URL(string: s),
              let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = u.host(percentEncoded: false), !host.isEmpty else { return nil }
        return u
    }

    public struct Refused: Error, Equatable, Sendable {
        public let why: String
    }

    /// Types refused whatever the extension says: launchers, scripts, bundles, links and location files.
    static let launcherTypes: [UTType] = [.executable, .unixExecutable, .script, .shellScript, .appleScript, .osaScript,
                                          .osaScriptBundle, .application, .applicationBundle, .applicationExtension,
                                          .bundle, .pluginBundle, .package, .aliasFile, .symbolicLink, .urlBookmarkData,
                                          .diskImage, .internetLocation, .internetShortcut]

    /// docs/18 §2, R7: what `openFile` may open, as the resolved URL to open, or why not. Allowed: a folder that is not
    /// a package, or a regular file whose type is content, with no execute bit. Refused: everything else, including a
    /// path whose target (after every symlink) is a launcher by extension or type, an app, a package, a bundle or an
    /// alias. Fail closed: a value that cannot be read refuses. Read-only.
    /// shortcut: package documents (.rtfd, a package-format .pages) are refused with the bundles; allow them by type if
    /// the owner wants them. shortcut: the target can change between this check and the open; only a process already
    /// running as the owner can swap it (and it needs no menu to run code). Open by descriptor if that ever matters.
    public static func openableFile(_ path: String) -> Result<URL, Refused> {
        func no(_ why: String) -> Result<URL, Refused> { .failure(Refused(why: why)) }
        guard path.utf8.count <= CompiledMenu.maxPathLength else { return no("the path is too long") }
        if let why = CompiledMenu.openFileProblem(path) { return no(why) }
        guard let real = realpath(path, nil) else { return no(errno == ENOENT ? "missing" : "the path cannot be resolved") }
        let target = String(cString: real)
        free(real)
        if let why = CompiledMenu.openFileProblem(target) { return no("its target: \(why)") }
        var st = stat()
        guard lstat(target, &st) == 0 else { return no("its target cannot be read") }
        let kind = st.st_mode & S_IFMT
        guard kind == S_IFDIR || kind == S_IFREG else { return no("not a regular file or a folder") }
        let url = URL(fileURLWithPath: target, isDirectory: kind == S_IFDIR)
        guard let v = try? url.resourceValues(forKeys: [.isPackageKey, .isApplicationKey, .isAliasFileKey, .contentTypeKey]),
              let isPackage = v.isPackage, let isApp = v.isApplication, let isAlias = v.isAliasFile,
              let type = v.contentType else { return no("its type cannot be read") }
        guard !isApp, !isPackage, !isAlias else { return no("an app, package, bundle or alias is never opened") }
        if launcherTypes.contains(where: { type.conforms(to: $0) }) { return no("type \(type.identifier) is a launcher type") }
        if kind == S_IFDIR { return type.conforms(to: .folder) ? .success(url) : no("type \(type.identifier) is not a folder") }
        guard st.st_mode & 0o111 == 0 else { return no("it has an execute bit") }
        guard !fileTypeRefused(type) else { return no("type \(type.identifier) is not a document") }
        return .success(url)
    }

    /// The file rule by type alone, without the extension list (R7's second layer): refused unless the type is content
    /// and no launcher type.
    public static func fileTypeRefused(_ type: UTType) -> Bool {
        launcherTypes.contains { type.conforms(to: $0) } || !type.conforms(to: .content)
    }

    /// The quit guard for an app found some other way (r17probe): its own identity, so only the list, the parent
    /// chain, the terminal, the activation policy and ambiguity can refuse it.
    @MainActor
    public static func quitRefusal(_ app: NSRunningApplication) -> String? {
        let f = AppReader.facts(app)
        return check(.quit, f.identity).refusal
    }
}
