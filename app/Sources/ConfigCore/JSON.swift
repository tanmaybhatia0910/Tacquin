// ConfigCore — the menu file as a JSON value (docs/18 §6, slice M8). The config app's document is the file's own JSON,
// not a decoded `MenuFile`: `MenuFile` drops unknown keys and an unsupported action's fields, so writing it back would
// lose what this build cannot read (docs/19 §3-§4 constructs, a later `confirmed` tag, a `runShortcut` node). Edits are
// surgical writes into this value; every reading of what the file MEANS goes through ShellCore's decoder and validator
// (`MenuDoc.file`, `MenuDoc.verdict`), never through these keys.
import Foundation

public enum JSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])
}

/// One step into a JSON value: an object key or an array index.
public enum JSONKey: Equatable, Sendable {
    case key(String)
    case index(Int)
}

extension JSON: Codable {
    /// Bool before numbers and Int before Double, so `true` stays a bool and `3` stays an integer (Foundation's
    /// decoder refuses a number as a Bool and a fraction as an Int).
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? c.decode(Int.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSON].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

extension JSON {
    /// A Codable value as JSON (ShellCore's own encoding of an action, a node or an app row).
    public init<T: Encodable>(_ value: T) {
        let d = (try? JSONEncoder().encode(value)) ?? Data()
        self = (try? JSONDecoder().decode(JSON.self, from: d)) ?? .null
    }

    /// Without the approvals of items (`confirmed`, docs/18 §2). A menu or a shared folder may be called that: those are objects.
    var withoutApprovals: JSON {
        switch self {
        case .array(let a): return .array(a.map(\.withoutApprovals))
        case .object(var o):
            if case .object? = o["confirmed"] {} else { o["confirmed"] = nil }
            return .object(o.mapValues(\.withoutApprovals))
        default: return self
        }
    }

    /// The value at `path`, or nil when any step is missing.
    public func at(_ path: [JSONKey]) -> JSON? { at(path[...]) }

    func at(_ path: ArraySlice<JSONKey>) -> JSON? {
        guard let k = path.first else { return self }
        switch (self, k) {
        case (.object(let o), .key(let s)): return o[s]?.at(path.dropFirst())
        case (.array(let a), .index(let i)) where a.indices.contains(i): return a[i].at(path.dropFirst())
        default: return nil
        }
    }

    /// Sets (or, with nil, removes) the value at `path`. Every step but the last must exist; false when one does not.
    @discardableResult
    public mutating func set(_ path: [JSONKey], _ value: JSON?) -> Bool { set(path[...], value) }

    mutating func set(_ path: ArraySlice<JSONKey>, _ value: JSON?) -> Bool {
        guard let k = path.first else { return false }
        let last = path.count == 1
        switch (self, k) {
        case (.object(var o), .key(let s)):
            if last {
                o[s] = value
            } else {
                guard var child = o[s], child.set(path.dropFirst(), value) else { return false }
                o[s] = child
            }
            self = .object(o)
            return true
        case (.array(var a), .index(let i)) where a.indices.contains(i):
            if last {
                guard let value else { return false }
                a[i] = value
            } else {
                guard a[i].set(path.dropFirst(), value) else { return false }
            }
            self = .array(a)
            return true
        default:
            return false
        }
    }
}
