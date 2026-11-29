import CoreGraphics

enum PiPPlacement {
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
