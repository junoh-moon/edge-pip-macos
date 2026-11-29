import CoreGraphics

enum PiPPlacement {
    static func hasVisibleArea(_ frame: CGRect, on display: CGRect) -> Bool {
        let overlap = frame.intersection(display)
        return !overlap.isNull && !overlap.isEmpty
    }

    static func isPresented(_ frame: CGRect, on display: CGRect, matching requested: CGRect?) -> Bool {
        guard let requested else { return display.insetBy(dx: -4, dy: -4).contains(frame) }
        // Compare all four edges to distinguish an intentional placement from
        // a window that WindowServer is sliding off the current Space.
        return hasVisibleArea(frame, on: display)
            && requested.insetBy(dx: -4, dy: -4).contains(frame)
            && frame.insetBy(dx: -4, dy: -4).contains(requested)
    }

    static func quartzFrame(_ frame: CGRect, screen: CGRect, quartzScreen: CGRect) -> CGRect {
        CGRect(x: quartzScreen.minX + frame.minX - screen.minX,
               y: quartzScreen.minY + screen.maxY - frame.maxY,
               width: frame.width, height: frame.height)
    }

    static func isTopRightTile(_ frame: CGRect, in bounds: CGRect) -> Bool {
        // macOS can leave spacing around the tile, depending on Desktop & Dock settings.
        let tile = topRightQuarter(of: bounds)
        let margin: CGFloat = 16
        return abs(frame.minX - tile.minX) <= margin
            && abs(frame.maxX - tile.maxX) <= margin
            && abs(frame.minY - tile.minY) <= margin
            && abs(frame.maxY - tile.maxY) <= margin
    }

    static func topRightQuarter(of bounds: CGRect) -> CGRect {
        CGRect(x: bounds.midX, y: bounds.midY, width: bounds.width / 2, height: bounds.height / 2)
    }
}
