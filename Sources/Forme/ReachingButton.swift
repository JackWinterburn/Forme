#if canImport(UIKit)
import UIKit

/// A button that's drawn small and can still be pressed by a finger.
class ReachingButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: min((bounds.width - 44) / 2, 0), dy: min((bounds.height - 44) / 2, 0)).contains(point)
    }
}
#endif
