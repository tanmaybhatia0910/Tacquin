// Rename slice (docs/19 Q13): Platform.RunLock, the single-instance lock of `tacquin run`. A second holder of the lock is
// refused; a pre-rename binary's lock is held too when its file is there, and that file is never created or written.
//
// SAFETY: temp folders only (MenuStoreTests.TempDir). RunLock.preRenamePath, the real one, is never opened here.
import Darwin
import Foundation
import Platform

enum RunLockTests {
    static func run(_ t: Checker) {
        t.section("rename (docs/19 Q13): RunLock holds run.lock and, when it is there, the pre-rename Glide/run.lock")
        let d = MenuStoreTests.TempDir()
        // What a pre-rename binary does (RunMode before the rename): create, open read-write, lock.
        func oldBinaryLocks(_ p: String) -> Bool {
            let fd = open(p, O_CREAT | O_RDWR, 0o600)
            return fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0
        }
        func stamp(_ p: String) -> [Int]? {
            var st = stat()
            guard lstat(p, &st) == 0 else { return nil }
            return [Int(st.st_size), st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec, Int(st.st_mode)]
        }

        let absent = d.path("Glide/run.lock")
        t.check(RunLock.acquire(d.path("a.lock"), ifPresent: [absent]), "no pre-rename lock file: the new lock is taken")
        t.check(!FileManager.default.fileExists(atPath: d.path("Glide")), "the pre-rename folder is not created")
        t.check(stamp(d.path("a.lock")).map { $0[3] & 0o777 } == 0o600, "the new lock file is 0600")
        t.check(!RunLock.acquire(d.path("a.lock"), ifPresent: []), "a second run is refused while the lock is held")

        let held = d.path("held.lock")
        t.check(oldBinaryLocks(held), "fixture: a pre-rename binary holds its lock")
        t.check(!RunLock.acquire(d.path("b.lock"), ifPresent: [held]), "a pre-rename binary running: tacquin run is refused")

        let free = d.path("free.lock")
        d.write("free.lock", Data("x".utf8))
        let before = stamp(free)
        t.check(RunLock.acquire(d.path("c.lock"), ifPresent: [free]), "pre-rename lock file there but free: taken too")
        t.check(before != nil && stamp(free) == before, "the pre-rename lock file is not written (size, mtime, mode same)")
        t.check(!oldBinaryLocks(free), "a pre-rename binary started now is refused by its own lock")
    }
}
