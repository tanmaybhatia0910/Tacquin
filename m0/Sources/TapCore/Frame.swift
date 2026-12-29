// TapCore — Contact and Frame value types (spec §3).
// Pure: no AppKit, no dlopen, no clock reads. Time arrives inside the frame.

/// One contact as TapCore sees it. Position in millimetres, origin at the pad's bottom-left, y up
/// (spec §2: position in mm = normalised × pad size; normalised origin is bottom-left).
public struct Contact: Sendable, Equatable {
    /// Stable for the life of one contact (spec §2).
    public var id: Int32
    /// True when the framework state is 3 (make touch) or 4 (touching); 5 (break touch) is lifted (spec §2).
    public var down: Bool
    public var xMM: Float
    public var yMM: Float
    /// Size field of the contact record (pressure proxy).
    public var size: Float

    public init(id: Int32, down: Bool, xMM: Float, yMM: Float, size: Float) {
        self.id = id
        self.down = down
        self.xMM = xMM
        self.yMM = yMM
        self.size = size
    }

    public static let empty = Contact(id: -1, down: false, xMM: 0, yMM: 0, size: 0)
}

/// One touch frame from one device. Fixed capacity so building and passing a frame never allocates.
public struct Frame: Sendable {
    public static let capacity = 16

    /// Frame timestamp in seconds, as delivered with the frame.
    public var timestamp: Double
    /// Option key held when the frame arrived (stamped by the harness; read only on a frame where a touch lands
    /// on an untouched pad, false otherwise). Used by the §5 modifier trigger at a candidate's first frame.
    public var optionDown: Bool
    public private(set) var count: Int = 0
    /// More contacts arrived than `capacity`. Every recogniser treats this as a rule break.
    public private(set) var overflow: Bool = false
    @usableFromInline var storage = InlineArray<16, Contact>(repeating: .empty)

    public init(timestamp: Double, optionDown: Bool = false) {
        self.timestamp = timestamp
        self.optionDown = optionDown
    }

    /// Appends a contact; past `capacity` the contact is dropped and `overflow` is set.
    public mutating func append(_ contact: Contact) {
        if count < Frame.capacity {
            storage[count] = contact
            count += 1
        } else {
            overflow = true
        }
    }

    public subscript(index: Int) -> Contact {
        precondition(index >= 0 && index < count, "Frame index out of range")
        return storage[index]
    }
}
