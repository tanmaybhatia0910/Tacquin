// ShellCore — docs/19 §4 (owner ruling, 2026-11-22): the recent ring shows the files' names. Only the HUD holds one of these
// (InkRingView.recents), filled by App from the reader. A name is kept by its file's id, never by a slot number, so one that
// comes late can never sit on another file's dot. No name enters ShellState, RingModel, an event or an effect: they carry
// the ids. Pure. `Icon` is the HUD's image type (this module has none).

public struct RecentNames<Icon>: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private var held: [UInt64: (name: String?, icon: Icon?)] = [:]
    public init() {}

    /// A new list in place of the last. `open`: the ids the ring on screen may show. Those stay as they are, named or not
    /// (frozen, as the list is), and go with the next list after the close; every other id not in `new` goes now.
    public mutating func take(_ new: [(id: UInt64, name: String, icon: Icon?)], open: [UInt64]) {
        let frozen = Set(open)
        held = held.filter { frozen.contains($0.key) }
        for n in new where !frozen.contains(n.id) {
            // ClipRow's init drops control and bidirectional characters and newlines, and is nil for a blank name.
            held[n.id] = (ClipRow(id: n.id, label: n.name)?.label, n.icon)
        }
    }

    /// The switch went off: every name goes, an open ring's too.
    public mutating func clear() { held = [:] }

    /// nil: not a recent slot, a slot with a label of its own (the owner's word wins), or no name held for its file.
    public func name(_ f: SlotFace) -> String? { f.labelled ? nil : f.recent.flatMap { held[$0]?.name } }
    public func icon(_ f: SlotFace) -> Icon? { f.recent.flatMap { held[$0]?.icon } }

    public var description: String { "<\(held.count) recent names>" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["count": held.count]) }
}
