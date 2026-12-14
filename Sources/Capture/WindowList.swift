import CoreGraphics
import Foundation

/// Decode WindowServer rows in their original front-to-back order. The
/// immediate picker uses global AppKit coordinates. The hover picker needs
/// local coordinates and only windows that intersect the overlay's display.
enum WindowList {
    static func read() -> [[String: Any]]? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
    }

    static func candidates(
        from rows: [[String: Any]], primaryMaxY: CGFloat, ownPID: pid_t, overlayScreen: CGRect? = nil
    ) -> [WindowCandidate] {
        rows.compactMap { info in
            guard let number = info[kCGWindowNumber as String] as? NSNumber,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let quartz = CGRect(dictionaryRepresentation: dictionary)
            else { return nil }

            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue
            let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            var bounds = DisplayCoordinates.flip(quartz, primaryMaxY: primaryMaxY)
            if let screen = overlayScreen {
                // Hover needs reliable ownership and layer metadata. The
                // instant picker historically tolerates missing fields.
                guard layer != nil, pid != nil, bounds.intersects(screen) else { return nil }
                bounds = bounds.offsetBy(dx: -screen.minX, dy: -screen.minY)
            }
            let ownerPID = pid ?? 0
            return WindowCandidate(
                windowNumber: number.intValue, bounds: bounds, layer: layer ?? 0,
                ownerPID: ownerPID, ownerName: info[kCGWindowOwnerName as String] as? String ?? "",
                windowName: info[kCGWindowName as String] as? String ?? "",
                isOwnedBySelf: ownerPID == ownPID
            )
        }
    }
}
