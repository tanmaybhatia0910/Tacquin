// Platform — JSON-lines run log on a background queue (the Log thread of 13 §3). Location per 13 §9:
// ~/Library/Application Support/Tacquin/logs/ (directory 0700, files 0600), each file capped at 5 MB. Rename slice
// (docs/19 Q13): runs before a rename logged to the old name's folder; that folder is never created, written, moved or deleted.
// PRIVACY (13 §4, §9): callers never pass app names, window titles, screen content, key codes, characters or the
// time of a key event. This writer adds nothing of its own beyond the line.
import Foundation

public final class LogWriter: @unchecked Sendable {
    public static let capBytes = 5 * 1024 * 1024
    public let url: URL
    private let q = DispatchQueue(label: "tacquin.log", qos: .background)
    private var handle: FileHandle?
    private var written = 0
    private var capped = false

    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Tacquin/logs", isDirectory: true)
    }

    /// Creates `<directory>/<command>-<timestamp>.jsonl`.
    public init(command: String, directory: URL = LogWriter.directory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        url = directory.appendingPathComponent("\(command)-\(f.string(from: Date())).jsonl")
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
    }

    /// Any thread. Values must be JSON-serialisable.
    public func log(_ record: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(record),
              let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
        write(json: data)
    }

    /// Any thread. One JSON object already encoded on one line (docs/19 C0: `record-strokes`, whose JSONEncoder
    /// writes numbers in their shortest form); the newline is added here. Same queue and cap as `log`.
    public func write(json data: Data) {
        var data = data
        data.append(0x0A)
        let line = data
        q.async { [self] in
            guard !capped, let h = handle else { return }
            if written + line.count > LogWriter.capBytes {
                capped = true
                h.write(Data("{\"type\":\"capped\",\"bytes\":\(written)}\n".utf8))
                return
            }
            h.write(line)
            written += line.count
        }
    }

    /// Flushes and closes (waits for queued lines).
    public func close() {
        q.sync {
            try? handle?.synchronize()
            try? handle?.close()
            handle = nil
        }
    }
}
