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

    static func isTopRightTile(_ frame: CGRect, in bounds: CGRect, aspect: CGSize = .zero) -> Bool {
        let quarter = topRightQuarter(of: bounds)
        let margin: CGFloat = 16
        guard abs(frame.maxX - quarter.maxX) <= margin, abs(frame.maxY - quarter.maxY) <= margin else { return false }
        func matchesSize(_ width: CGFloat, _ height: CGFloat) -> Bool {
            abs(frame.width - width) <= margin && abs(frame.height - height) <= margin
        }
        if matchesSize(quarter.width, quarter.height) { return true }
        // AppKit can preserve the video's aspect ratio when it tiles our window.
        guard aspect.width > 0, aspect.height > 0 else { return false }
        let ratio = aspect.width / aspect.height
        let width = min(quarter.width, quarter.height * ratio)
        return matchesSize(width, width / ratio)
    }

    static func coversFullscreenDisplay(_ display: CGRect, windows: [CGRect]) -> Bool {
        let tolerance: CGFloat = 12
        let body = CGRect(x: display.minX + tolerance, y: display.minY + 48,
                          width: display.width - 2 * tolerance, height: display.height - 48 - tolerance)
        // Some fullscreen apps use a separate, overlapping window for the
        // header. Both parts must cover the display width and reach each other.
        return windows.contains { content in
            guard content.contains(body) else { return false }
            return windows.contains { header in
                header.minX <= body.minX && header.maxX >= body.maxX
                    && header.minY <= display.minY + 4 && header.maxY >= content.minY
            }
        }
    }

    static func topRightQuarter(of bounds: CGRect) -> CGRect {
        CGRect(x: bounds.midX, y: bounds.midY, width: bounds.width / 2, height: bounds.height / 2)
    }
}
