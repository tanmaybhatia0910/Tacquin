// ShellCore — docs/11 §15: where the menu dial's options sit inside the ring. Pure; units are the caller's.
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct DialLayout: Equatable, Sendable {
    /// Option k's centre from the ring's centre (y up): k * 360 / n degrees clockwise from the top.
    public let centres: [Point]
    public let radius: Double

    /// `n` equal discs in a circle of radius `within`, as large as they fit with `gap` between neighbours.
    public init(count n: Int, within: Double, gap: Double) {
        guard n > 1 else { centres = n == 1 ? [Point(x: 0, y: 0)] : []; radius = within; return }
        let orbit = (within + gap / 2) / (1 + sin(.pi / Double(n)))
        radius = within - orbit
        centres = (0..<n).map { k in
            let a = Double(k) * 2 * .pi / Double(n)
            return Point(x: orbit * sin(a), y: orbit * cos(a))
        }
    }
}
