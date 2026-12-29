// docs/19 §5 row C3: ClipCore, pure. Marker types and excluded apps never reach `read`; oversize, blank, duplicate,
// expiry and the 15 cap; label cleaning; ClipItem never shows its text. Row C4, its pure parts: ClipCapture through a
// fake pasteboard on its own queue (off by default, no call while off or suspended, own write, clear, count, logs
// without text) and the probe's lines. Fake pasteboards only: nothing here touches the system clipboard.
import ClipCapture
import ClipCore
import Foundation

enum ClipTests {
    static func run(_ t: Checker) {
        neverRead(t)
        limits(t)
        labels(t)
        redaction(t)
        clear(t)
        capture(t)
        probe(t)
    }

    static let plain = ClipPolicy.plainTextType

    /// A pasteboard for the policy: type names, and data that only `readPlainText()` hands out (counted).
    final class Board: PasteboardReading {
        var typeNames: [String]
        var data: Data?
        private(set) var reads = 0
        init(_ text: String?, types: [String] = [ClipTests.plain]) {
            typeNames = types
            data = text.map { Data($0.utf8) }
        }
        func types() -> [String] { typeNames }
        func readPlainText() -> Data? { reads += 1; return data }
    }

    /// One offer from a plain front app, at `now`.
    static func offer(_ s: inout ClipStore, _ b: Board, change: Int = 1, app: String? = "com.example.editor",
                      secure: Bool = false, now: Double = 0) -> ClipVerdict {
        s.offer(b, change: change, frontApp: app, secureInput: secure, now: now)
    }

    static func texts(_ s: ClipStore, now: Double = 0) -> [String] {
        s.summaries(now: now).map { s.text(id: $0.id) ?? "?" }
    }

    static func neverRead(_ t: Checker) {
        t.section("clipboard policy (docs/19 C3): what is never read")
        var s = ClipStore()
        for m in ClipPolicy.builtInMarkerTypes.sorted() {
            let b = Board("secret", types: [plain, m])
            t.check(offer(&s, b) == .marker && b.reads == 0, "marker type \(m) is skipped, read never called")
        }
        for m in ["ORG.NSPASTEBOARD.CONCEALEDTYPE", "org.nspasteboard.concealedtype", "Org.NSPasteboard.TransientType"] {
            let b = Board("secret", types: [m, plain])
            t.check(offer(&s, b) == .marker && b.reads == 0, "a marker in another case (\(m)) is skipped too")
        }
        for app in ClipPolicy.builtInExcludedApps.sorted() {
            let b = Board("secret")
            t.check(offer(&s, b, app: app) == .excludedApp && b.reads == 0, "excluded app \(app): read never called")
        }
        let b1 = Board("secret")
        t.check(offer(&s, b1, app: "COM.1PASSWORD.1PASSWORD") == .excludedApp && b1.reads == 0,
                "bundle ids match in any case")
        let b2 = Board("secret")
        t.check(offer(&s, b2, app: nil) == .excludedApp && b2.reads == 0, "an unknown front app is skipped, not read")
        let b3 = Board("secret")
        t.check(offer(&s, b3, secure: true) == .secureInput && b3.reads == 0, "under Secure Event Input nothing is read")
        let b4 = Board("secret", types: ["public.png", "public.rtf"])
        t.check(offer(&s, b4) == .noText && b4.reads == 0, "no plain-text type: skipped, not read")
        t.check(s.count == 0, "nothing above was stored", "\(s.count)")

        // The menu file can add excluded apps, never remove a built-in one.
        let added = ClipPolicy().excluding(["com.example.Vault"])
        t.check(added.excludedApps.isSuperset(of: ClipPolicy.builtInExcludedApps) && added.excludedApps.contains("com.example.vault"),
                "excluding() adds to the built-in list and keeps all of it")
        t.check(ClipPolicy().excluding([]) == ClipPolicy() && ClipPolicy().excluding(["com.apple.keychainaccess"]) == ClipPolicy(),
                "excluding nothing, or a built-in id, leaves the policy as compiled")
        var custom = ClipStore(policy: added)
        let b5 = Board("secret")
        t.check(offer(&custom, b5, app: "com.example.vault") == .excludedApp && b5.reads == 0, "an added app is excluded")
        let b6 = Board("secret")
        t.check(offer(&custom, b6, app: "com.agilebits.onepassword7") == .excludedApp && b6.reads == 0,
                "a built-in app stays excluded under a policy with additions")

        // Tacquin's own write (docs/19 §2 check 5): metadata only, so it comes before every other check.
        var own = ClipStore()
        own.noteOwnWrite(change: 7)
        let b7 = Board("copied back")
        t.check(own.offer(b7, change: 7, frontApp: "com.example.editor", secureInput: false, now: 0) == .ownWrite
                && b7.reads == 0 && own.count == 0, "Tacquin's own change is not taken and not read")
        let b8 = Board("next copy")
        t.check(own.offer(b8, change: 8, frontApp: "com.example.editor", secureInput: false, now: 0) == .added
                && b8.reads == 1, "the change after it is taken again (read once)")
    }

    static func limits(_ t: Checker) {
        t.section("clipboard store (docs/19 C3): size, blank, duplicate, expiry, cap")
        var s = ClipStore()
        let max = String(repeating: "a", count: 16 * 1024)
        t.check(offer(&s, Board(max)) == .added && s.count == 1, "16 KB exactly is taken")
        let over = Board(max + "b")
        t.check(offer(&s, over) == .tooLarge && s.count == 1 && over.reads == 1, "16 KB + 1 byte is skipped whole, never cut")
        let multi = Board(String(repeating: "é", count: 8 * 1024 + 1))     // 2 bytes each: over by bytes, not by characters
        t.check(offer(&s, multi) == .tooLarge, "the limit counts UTF-8 bytes")
        s.clear()

        for blank in ["", "   ", " \n\t\r\n ", "\u{202E}\u{0}\u{7}", "\u{2028}\u{3000}"] {
            t.check(offer(&s, Board(blank)) == .blank, "blank text is skipped: \(blank.unicodeScalars.map { String($0.value, radix: 16) })")
        }
        let bad = Board(nil)
        bad.data = Data([0xFF, 0xFE, 0x41])
        t.check(offer(&s, bad) == .noText, "invalid UTF-8 is skipped")
        t.check(offer(&s, Board(nil)) == .unreadable, "a read that returns nothing (macOS refused) is skipped")
        t.check(s.count == 0, "nothing above was stored")

        // Duplicate: moved to the front, same id, no second copy.
        _ = offer(&s, Board("alpha"), now: 10)
        _ = offer(&s, Board("beta"), now: 20)
        let alphaID = s.summaries(now: 20).last?.id
        t.check(offer(&s, Board("alpha"), now: 30) == .movedToFront && s.count == 2, "the same text again is not added twice")
        t.check(texts(s, now: 30) == ["alpha", "beta"] && s.summaries(now: 30).first?.id == alphaID,
                "it moves to the front and keeps its id")

        // Expiry: 24 h after its last copy (alpha re-copied at 30, beta copied at 20).
        let day = 24.0 * 3600
        t.check(texts(s, now: 20 + day) == ["alpha", "beta"], "an item exactly 24 h old is still shown")
        t.check(texts(s, now: 20 + day + 1) == ["alpha"], "an item over 24 h old is left out of the summaries")
        t.check(s.expire(now: 20 + day + 1) == 1 && s.count == 1, "expire() drops it")
        t.check(s.expire(now: 30 + day + 1) == 1 && s.count == 0, "and the re-copied one 24 h after its own copy")

        // The cap: 15, the oldest goes.
        var ids: [UInt64] = []
        for i in 1...16 {
            _ = offer(&s, Board("item \(i)"), now: 100 + Double(i))
            if let id = s.summaries(now: 200).first?.id { ids.append(id) }
        }
        t.check(s.count == 15, "at most 15 items", "\(s.count)")
        t.check(s.text(id: ids[0]) == nil && s.text(id: ids[1]) == "item 2", "the oldest is dropped first")
        t.check(texts(s, now: 200).first == "item 16" && texts(s, now: 200).last == "item 2", "newest first")
        // An expired item does not count against the cap of a later copy.
        _ = offer(&s, Board("late"), now: 117 + day)
        t.check(s.count == 1 && texts(s, now: 117 + day) == ["late"], "expired items are dropped before a new one is added")
    }

    static func labels(_ t: Checker) {
        t.section("clipboard labels (docs/19 C3): one clean line, 24 characters")
        let cases: [(String, String, String)] = [
            ("short", "short", "plain text is kept"),
            ("  \n\n   hello   world \t again\nsecond line", "hello world again", "first non-blank line, whitespace collapsed"),
            ("a\r\nb", "a", "CRLF ends a line"),
            ("\u{2028}first\u{2029}second", "first", "Unicode line and paragraph separators end a line"),
            ("bell\u{7}esc\u{1B}[31mred\u{0}nul\u{7F}del", "bellesc[31mrednuldel", "control characters are removed"),
            ("\u{202E}cod.exe\u{202C} \u{2066}x\u{2069}\u{200F}", "cod.exe x", "bidirectional controls are removed"),
            ("\u{7}\u{202E}\n  real", "real", "a line of only controls counts as blank"),
            (String(repeating: "x", count: 24), String(repeating: "x", count: 24), "exactly 24 characters: no ellipsis"),
            (String(repeating: "y", count: 25), String(repeating: "y", count: 24) + "…", "25 characters: cut to 24 plus …"),
            (String(repeating: "🇨🇭", count: 30), String(repeating: "🇨🇭", count: 24) + "…", "characters, not bytes or scalars"),
            ("e\u{301}" + String(repeating: "z", count: 23), "e\u{301}" + String(repeating: "z", count: 23), "a combining mark stays with its letter"),
            ("   ", "", "nothing visible: an empty label"),
        ]
        for (text, want, name) in cases {
            let got = ClipStore.label(text)
            t.check(got == want, name, "got \(got.unicodeScalars.map { String($0.value, radix: 16) })")
        }
        var s = ClipStore()
        _ = offer(&s, Board("\u{202E}  Line one is long enough to be cut here\nline two"))
        t.check(s.summaries(now: 0).map(\.label) == ["Line one is long enough …"], "summaries carry the cleaned label")
    }

    /// Everything a log line, `print`, a crash report string or a JSON record could be made from.
    static func renderings<T>(_ v: T) -> [String] {
        var dumped = ""
        dump(v, to: &dumped)
        var r = [String(describing: v), String(reflecting: v), "\(v)", dumped, String(describing: [v]),
                 String(describing: Optional(v)), String(describing: Mirror(reflecting: v).children.map { "\($0.label ?? ""): \($0.value)" })]
        if let e = v as? Encodable, let d = try? JSONEncoder().encode(AnyEncodable(e)) { r.append(String(decoding: d, as: UTF8.self)) }
        return r
    }

    struct AnyEncodable: Encodable {
        let v: Encodable
        init(_ v: Encodable) { self.v = v }
        func encode(to e: Encoder) throws { try v.encode(to: e) }
    }

    static func redaction(_ t: Checker) {
        t.section("clipboard privacy (docs/19 C3): no string conversion shows the text")
        let secret = "hunter2-Sw0rdfish"
        let item = ClipItem(id: 3, text: secret, capturedAt: 12)
        t.check(item.description == "<clip 17 bytes>" && String(describing: item) == "<clip 17 bytes>", "ClipItem prints as <clip n bytes>")
        let leaks = { (r: [String]) in r.filter { $0.contains("hunter") || $0.contains("Sw0rd") } }
        t.check(leaks(renderings(item)).isEmpty, "print, reflecting, interpolation, dump, arrays, optionals, Mirror: no text",
                leaks(renderings(item)).joined(separator: " | "))
        let json = (try? JSONEncoder().encode(item)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(!json.isEmpty && !json.contains("hunter") && json.contains("\"bytes\":17"), "ClipItem's JSON is counts only", json)
        let obj = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        t.check(obj.map { Set($0.keys) } == ["id", "bytes", "capturedAt"], "the JSON keys are id, bytes and capturedAt")

        var s = ClipStore()
        _ = offer(&s, Board(secret))
        t.check(leaks(renderings(s)).isEmpty && s.description == "<clip store 1 items>", "ClipStore prints counts only",
                leaks(renderings(s)).joined(separator: " | "))
        let sum = s.summaries(now: 0)
        t.check(sum.first?.label == secret, "the label itself is the text (it is for the ring)")
        t.check(leaks(renderings(sum)).isEmpty && leaks(renderings(sum[0])).isEmpty, "ClipSummary prints counts only",
                leaks(renderings(sum)).joined(separator: " | "))
        let codes = ClipVerdict.allCases.map(\.rawValue)
        t.check(codes.allSatisfy { $0.allSatisfy { $0.isLowercase || $0 == "_" } }, "verdicts are reason codes: \(codes)")
    }

    static func clear(_ t: Checker) {
        t.section("clipboard clear (docs/19 C3)")
        var s = ClipStore()
        _ = offer(&s, Board("one"))
        _ = offer(&s, Board("two"))
        let before = s.summaries(now: 0).map(\.id)
        t.check(s.clear() == 2 && s.count == 0 && s.summaries(now: 0).isEmpty, "clear() empties the store and says how many")
        t.check(before.allSatisfy { s.text(id: $0) == nil }, "no text is left for an old id")
        _ = offer(&s, Board("one"))
        t.check(s.summaries(now: 0).first.map { !before.contains($0.id) } == true, "ids are never reused after a clear")
        t.check(s.clear() == 1 && s.clear() == 0, "clearing an empty store removes nothing")
    }
}

// MARK: C4, ClipCapture through a fake pasteboard

extension ClipTests {
    /// The system clipboard for ClipCapture. Counts every call, so "no pasteboard call at all" can be checked. Touched
    /// only on the capture's queue (the test mutates it inside `q.sync`).
    final class FakeBoard: ClipBoard, @unchecked Sendable {
        var change = 100
        var typeNames = [ClipTests.plain]
        var data: Data? = Data("txt-before-switch".utf8)
        private(set) var calls = 0, reads = 0, writes = 0
        var changeCount: Int { calls += 1; return change }
        var access: String { "fake" }
        func types() -> [String] { calls += 1; return typeNames }
        func readPlainText() -> Data? { calls += 1; reads += 1; return data }
        func writePlainText(_ text: String) -> Int {
            calls += 1; writes += 1
            copy(text)
            return change
        }
        /// Another app copies.
        func copy(_ text: String, types: [String] = [ClipTests.plain]) {
            change += 1
            typeNames = types
            data = Data(text.utf8)
        }
        var text: String? { data.map { String(decoding: $0, as: UTF8.self) } }
    }

    /// What the capture asks of App: the front app, Secure Event Input, the clock, and the log it writes.
    final class Env: @unchecked Sendable {
        private let lock = NSLock()
        private var _app: String? = "com.example.editor", _secure = false, _now = 0.0
        private var _records: [[String: Any]] = []
        var app: String? { get { lock.withLock { _app } } set { lock.withLock { _app = newValue } } }
        var secure: Bool { get { lock.withLock { _secure } } set { lock.withLock { _secure = newValue } } }
        var now: Double { get { lock.withLock { _now } } set { lock.withLock { _now = newValue } } }
        var records: [[String: Any]] { lock.withLock { _records } }
        func add(_ r: [String: Any]) { lock.withLock { _records.append(r) } }
    }

    static func capture(_ t: Checker) {
        t.section("clipboard capture (docs/19 C4): fake pasteboard on the capture's own queue")
        let q = DispatchQueue(label: "selftest.clipboard")
        let board = FakeBoard(), env = Env()
        let c = ClipCapture(board: board, secureInput: { env.secure }, frontApp: { env.app }, queue: q,
                            now: { env.now }, log: { env.add($0) })
        func settle() { q.sync {} }
        func copied(_ text: String, types: [String] = [plain]) {
            q.sync { board.copy(text, types: types) }
            c.poll()
            settle()
        }
        let pw = "txt-Pa55w0rd!"

        c.poll(); settle()
        t.check(!c.isOn && !c.isPolling && c.count == 0 && board.calls == 0, "off by default: no timer, not one pasteboard call")
        copied("txt-while-off")
        t.check(board.calls == 0 && c.count == 0, "a copy while off is never seen")

        c.setOn(true); settle()
        t.check(c.isOn && c.isPolling, "switched on: polling")
        c.poll(); settle()
        t.check(c.count == 0 && board.reads == 0, "what was on the clipboard before the switch is not taken")
        copied("txt-plain-one")
        t.check(c.count == 1 && board.reads == 1, "a plain-text copy raises the count (one read)")
        c.poll(); settle()
        t.check(c.count == 1 && board.reads == 1, "no change: nothing read")
        copied(pw, types: [plain, "org.nspasteboard.ConcealedType"])
        t.check(c.count == 1 && board.reads == 1, "a password manager's concealed copy: count unchanged, not read")
        copied(pw, types: [plain, "com.agilebits.onepassword"])
        t.check(c.count == 1 && board.reads == 1, "an older vendor marker: count unchanged, not read")
        env.app = "com.1password.1password"
        copied(pw)
        t.check(c.count == 1 && board.reads == 1, "a copy while an excluded app is in front: not read")
        env.app = "com.example.editor"
        env.secure = true
        copied(pw)
        t.check(c.count == 1 && board.reads == 1, "under Secure Event Input: not read")
        env.secure = false

        // Copy back (the later C5 verb). The first item of a fresh store has id 1.
        c.copy(1); settle()
        t.check(board.writes == 1 && q.sync { board.text } == "txt-plain-one" && q.sync { board.typeNames } == [plain],
                "copy(id) puts the item back as plain text only")
        c.poll(); settle()
        t.check(c.count == 1 && board.reads == 1, "Tacquin's own write is not taken again (not even read)")
        c.copy(999); settle()
        t.check(board.writes == 1, "an unknown id writes nothing")
        copied("txt-plain-two")
        t.check(c.count == 2 && board.reads == 2, "the next copy after the own write is taken")

        // Sleep or lock: no polling at all, and what changed meanwhile is not taken.
        c.setSuspended(true); settle()
        let calls = board.calls
        copied("txt-while-locked")
        t.check(!c.isPolling && board.calls == calls && c.count == 2, "asleep or locked: no timer, no pasteboard call")
        c.setSuspended(false); settle()
        c.poll(); settle()
        t.check(c.isPolling && c.count == 2 && board.reads == 2, "after wake or unlock: a change made meanwhile is not taken")

        c.clear(); settle()
        t.check(c.count == 0 && c.isOn && c.isPolling, "Clear empties the history; capture stays on")
        copied("txt-after-clear")
        t.check(c.count == 1, "and the next copy is taken")
        env.now = 24 * 3600 + 1
        c.poll(); settle()
        t.check(c.count == 0, "items expire 24 h after their copy on the capture's clock")
        copied("txt-last")
        c.setOn(false); settle()
        let off = board.calls
        copied("txt-after-off")
        c.copy(4); settle()
        t.check(!c.isOn && !c.isPolling && c.count == 0 && board.calls == off && board.writes == 1,
                "switched off: history cleared, no timer, no pasteboard call, nothing copied back")

        // The log: reason codes and counts only.
        let texts = ["txt-before-switch", "txt-while-off", "txt-plain-one", pw, "txt-plain-two", "txt-while-locked",
                     "txt-after-clear", "txt-last", "txt-after-off", "Pa55", "plain-one"]
        let lines = env.records.compactMap { (try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } }
        t.check(lines.count == env.records.count && !lines.isEmpty, "every log record is JSON (\(lines.count) lines)")
        let leaking = lines.filter { l in texts.contains { l.contains($0) } }
        t.check(leaking.isEmpty, "no clipboard text in any log line", leaking.joined(separator: " | "))
        let allowed: Set<String> = Set(ClipVerdict.allCases.map(\.rawValue)
            + ["clip", "clip_switch", "clip_clear", "clip_copy", "fake"])
        let strings = env.records.flatMap { $0.values.compactMap { $0 as? String } }
        t.check(strings.allSatisfy(allowed.contains), "every string in the log is a type, a reason code or the access setting",
                strings.filter { !allowed.contains($0) }.joined(separator: ", "))
        let verdicts = env.records.compactMap { $0["verdict"] as? String }
        t.check(["added", "marker", "excluded_app", "secure_input", "own_write"].allSatisfy(verdicts.contains),
                "the log carries the reason of each skip", verdicts.joined(separator: ","))
    }

    static func probe(_ t: Checker) {
        t.section("clipboard probe (docs/19 C4, R3): never the contents")
        let b = FakeBoard()
        b.copy("txt-probe-secret", types: [plain, "org.nspasteboard.ConcealedType"])
        let l1 = ClipCapture.probe(b, frontApp: "com.example.terminal", secureInput: false).joined(separator: "\n")
        t.check(b.reads == 0 && l1.contains("NOT read") && l1.contains("org.nspasteboard.ConcealedType"),
                "a concealed copy: type names listed, the text not read", l1)
        b.copy("txt-probe-plain")
        let l2 = ClipCapture.probe(b, frontApp: "com.example.terminal", secureInput: false).joined(separator: "\n")
        t.check(b.reads == 1 && l2.contains("macOS allowed it"), "plain text: read once, says macOS allowed it", l2)
        b.data = nil
        let l3 = ClipCapture.probe(b, frontApp: "com.example.terminal", secureInput: false).joined(separator: "\n")
        t.check(b.reads == 2 && l3.contains("macOS returned nothing"), "a refused read is reported as such", l3)
        let all = [l1, l2, l3].joined()
        t.check(!all.contains("txt-probe") && !all.contains("15 bytes") && !all.contains("16 bytes"),
                "the probe prints neither the text nor its length")
        b.copy("txt-probe-plain")
        let l4 = ClipCapture.probe(b, frontApp: "com.example.terminal", secureInput: true).joined(separator: "\n")
        t.check(b.reads == 2 && l4.contains("secure_input"), "under Secure Event Input the probe does not read either")
    }
}
