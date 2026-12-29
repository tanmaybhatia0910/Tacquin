// Platform — the single-instance lock of `run` (slice 9): two copies would install two taps. flock dies with its
// process, so the lock never goes stale. A test build from before the rename to Tacquin locks
// `Glide/run.lock`, so that file is locked too when it is there: opened read-only, never
// created or written, so the old folder gets no write.
import Darwin
import Foundation

public enum RunLock {
    /// The lock a test build from before the rename holds.
    public static var preRenamePath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Glide/run.lock").path
    }

    /// true: this process now holds `path` (created 0600 if missing) and every file of `ifPresent` that exists; the
    /// descriptors stay open until exit. false: another process holds one of them (the caller exits; nothing is closed).
    public static func acquire(_ path: String, ifPresent: [String]) -> Bool {
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { return false }
        return ifPresent.allSatisfy { p in
            let old = open(p, O_RDONLY | O_NONBLOCK)    // no O_CREAT; O_NONBLOCK: a FIFO there cannot block the open
            return old < 0 || flock(old, LOCK_EX | LOCK_NB) == 0
        }
    }
}
