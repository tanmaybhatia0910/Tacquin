// docs/18 §6, M8: Tacquin Config's GUI, every control, driven headless by the app's own hidden `tacquin-config --selftest`
// (TacquinConfig/SelfTest.swift) in a child process; then Tacquin's own loader (MenuStore) reads every file it saved, and the
// repo fixtures it copied are checked byte for byte. SAFETY: the child runs only when the tacquin-config next to this binary
// carries the harness marker (an older build would open its window on the real menu.json); it writes only in its own
// mkdtemp folder, removed here. No reducer steps (registered last).
import Foundation
import Platform
import ShellCore

enum ConfigAppTests {
    static let marker = "tacquin-config-gui-selftest-v1"  // TacquinConfig's SelfTest.marker
    static let fixtures = ["examples/menu-per-app.json", "examples/menu-6-4.json", "backups/menu-radial-default-20261117.json"]

    static func run(_ t: Checker) {
        t.section("M8 Tacquin Config GUI: every control driven headless (tacquin-config --selftest, a child process)")
        let fm = FileManager.default
        guard let bin = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("tacquin-config").path,
              let image = fm.contents(atPath: bin), image.range(of: Data(marker.utf8)) != nil else {
            print("  PASS-SKIP no tacquin-config with the GUI harness next to selftest (swift build builds it): nothing run")
            return
        }
        let before = fixtures.map(ConfigTests.repoFile)
        let out = fm.temporaryDirectory.appendingPathComponent("tacquin-config-report-\(UUID().uuidString).json").path
        guard fm.createFile(atPath: out, contents: nil, attributes: [.posixPermissions: 0o600]), let sink = FileHandle(forWritingAtPath: out) else {
            t.check(false, "a report file in the temp folder")
            return
        }
        defer { try? fm.removeItem(atPath: out) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["--selftest", "--keep"]
        p.standardOutput = sink  // a file, not a pipe: a full pipe cannot stall the child
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            t.check(false, "tacquin-config --selftest starts", "\(error)")
            return
        }
        let deadline = Date().addingTimeInterval(120)
        while p.isRunning, Date() < deadline { usleep(20_000) }
        if p.isRunning {
            p.terminate()
            t.check(false, "tacquin-config --selftest finishes within 120 s")
            return
        }
        try? sink.close()
        guard let data = fm.contents(atPath: out), let r = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let checks = r["checks"] as? [[String: Any]], let dir = r["dir"] as? String, let home = r["home"] as? String else {
            t.check(false, "tacquin-config --selftest writes its JSON report", "exit \(p.terminationStatus)")
            return
        }
        // Remove only the child's own mkdtemp folder, in this user's temp folder.
        let tmp = fm.temporaryDirectory.resolvingSymlinksInPath().path
        let own = (dir as NSString).deletingLastPathComponent == tmp && (dir as NSString).lastPathComponent.hasPrefix("tacquin-config-selftest.")
        defer { if own { try? fm.removeItem(atPath: dir) } }
        t.check(own, "the child worked in its own temp folder only", dir)

        for c in checks {
            t.check(c["ok"] as? Bool == true, "GUI \(c["control"] as? String ?? "?"): \(c["what"] as? String ?? "?")", c["detail"] as? String ?? "")
        }
        t.check(p.terminationStatus == 0 && r["failures"] as? Int == 0 && checks.count > 100 && r["harness"] as? String == marker,
                "tacquin-config --selftest exits 0: \(checks.count) checks, none failed", "exit \(p.terminationStatus)")

        let saved = r["saved"] as? [[String: Any]] ?? []
        for s in saved {
            let what = s["what"] as? String ?? "?"
            guard let path = s["path"] as? String, path.hasPrefix(dir + "/") else {
                t.check(false, "GUI save, \(what): inside the child's temp folder")
                continue
            }
            let tacquin = MenuStore.read(path).flatMap { MenuStore.decode($0, home: home) }
            let mode = ((try? fm.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber)?.intValue
            t.check((try? tacquin.get()) != nil && mode == 0o600, "GUI save, \(what): Tacquin's own loader (MenuStore) accepts the file (0600)",
                    "\(tacquin) mode \(String(describing: mode))")
            if s["same"] as? Bool == true, let src = s["source"] as? String {
                let was = try? MenuStore.decode(ConfigTests.repoFile(src), home: home).get().set
                t.check(was != nil && (try? tacquin.get().set) == was, "GUI save, \(what): Tacquin compiles it to the same menus as \(src)")
            }
        }
        t.check(saved.count >= 3, "the GUI test saved at least 3 files for Tacquin's loader to read", "\(saved.count)")
        t.check(fixtures.map(ConfigTests.repoFile) == before,
                "the repo fixtures the GUI test copied are byte-identical afterwards (\(before.filter { !$0.isEmpty }.count) present)")
    }
}
