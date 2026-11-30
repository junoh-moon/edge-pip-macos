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

    static func isSystemTopRightTile(_ frame: CGRect, display: CGRect, visibleFrame: CGRect, aspect: CGSize) -> Bool {
        // macOS can round a system tile one point beyond the display edge.
        guard display.insetBy(dx: -1, dy: -1).contains(frame) else { return false }
        return isTopRightTile(frame, in: visibleFrame, aspect: aspect)
            || isTopRightTile(frame, in: display, aspect: aspect)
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
        let bottom = display.maxY - tolerance
        let wide = windows.filter {
            $0.minX <= display.minX + tolerance && $0.maxX >= display.maxX - tolerance &&
                $0.maxY > display.minY
        }.sorted { $0.minY < $1.minY }
        // Require a single main surface for most of the screen, so stacked
        // desktop tiles are not mistaken for fullscreen.
        guard let top = wide.first, top.minY <= display.minY + 4,
              wide.contains(where: { $0.minY <= display.minY + display.height / 4 && $0.maxY >= bottom })
        else { return false }
        var covered = top.maxY
        // Chromium can split the fullscreen toolbar across several windows
        // and report a one-point seam between the toolbar and the video area.
        for window in wide.dropFirst() {
            if window.minY > covered + 2 { break }
            covered = max(covered, window.maxY)
        }
        return covered >= bottom
    }

    static func topRightQuarter(of bounds: CGRect) -> CGRect {
        CGRect(x: bounds.midX, y: bounds.midY, width: bounds.width / 2, height: bounds.height / 2)
    }

    static func topRightTile(of bounds: CGRect, aspect: CGSize, backingScale: CGFloat) -> CGRect {
        let quarter = topRightQuarter(of: bounds)
        guard aspect.width > 0, aspect.height > 0, aspect.width.isFinite, aspect.height.isFinite,
              backingScale > 0, backingScale.isFinite else { return quarter }
        let scale = min(quarter.width / aspect.width, quarter.height / aspect.height)
        func aligned(_ length: CGFloat, within limit: CGFloat) -> CGFloat {
            min((length * backingScale).rounded(), (limit * backingScale).rounded(.down)) / backingScale
        }
        let width = aligned(aspect.width * scale, within: quarter.width)
        let height = aligned(aspect.height * scale, within: quarter.height)
        return CGRect(x: bounds.maxX - width, y: bounds.maxY - height, width: width, height: height)
    }
}
