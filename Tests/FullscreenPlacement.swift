import CoreGraphics

@main struct FullscreenPlacement {
    static func main() {
        let display = CGRect(x: -1920, y: 240, width: 1920, height: 1080)
        let desktop = CGRect(x: -1920, y: 296, width: 1920, height: 992)
        let fullscreen = PiPPlacement.topRightQuarter(of: display)
        precondition(fullscreen == CGRect(x: -960, y: 780, width: 960, height: 540))
        precondition(fullscreen.maxX == display.maxX && fullscreen.maxY == display.maxY)
        let normal = PiPPlacement.topRightQuarter(of: desktop)
        precondition(normal.maxY == desktop.maxY && normal.height == desktop.height / 2)
        precondition(PiPPlacement.isTopRightTile(normal.insetBy(dx: 8, dy: 8), in: desktop))
        precondition(PiPPlacement.isTopRightTile(fullscreen, in: display))
        precondition(!PiPPlacement.isTopRightTile(normal.offsetBy(dx: 0, dy: -480), in: desktop))
        precondition(!PiPPlacement.isTopRightTile(normal.offsetBy(dx: -940, dy: 0), in: desktop))
        precondition(!PiPPlacement.isTopRightTile(CGRect(x: -320, y: 1088, width: 320, height: 200), in: desktop))

        // A widescreen video keeps its aspect ratio in the system's tile,
        // leaving a shorter PiP below the menu bar on a 16:10 display.
        let actualDisplay = CGRect(x: 0, y: 0, width: 1710, height: 1068)
        let workArea = CGRect(x: 0, y: 0, width: 1710, height: 1043)
        let videoAspect = CGSize(width: 16, height: 9)
        let systemTile = CGRect(x: 855, y: 562, width: 855, height: 481)
        precondition(PiPPlacement.isTopRightTile(systemTile, in: workArea, aspect: videoAspect))
        precondition(!PiPPlacement.isTopRightTile(systemTile.offsetBy(dx: 0, dy: -30), in: workArea, aspect: videoAspect))
        precondition(!PiPPlacement.isTopRightTile(systemTile, in: workArea, aspect: CGSize(width: 4, height: 3)))
        precondition(PiPPlacement.topRightQuarter(of: actualDisplay).maxY == actualDisplay.maxY)
        let widescreenTile = PiPPlacement.topRightTile(of: actualDisplay, aspect: videoAspect, backingScale: 2)
        precondition(widescreenTile == CGRect(x: 855, y: 587, width: 855, height: 481))
        precondition(PiPPlacement.quartzFrame(widescreenTile, screen: actualDisplay, quartzScreen: actualDisplay)
            == CGRect(x: 855, y: 0, width: 855, height: 481))
        let portrait = CGSize(width: 9, height: 16)
        let portraitTile = PiPPlacement.topRightTile(of: actualDisplay, aspect: portrait, backingScale: 2)
        precondition(portraitTile.size == CGSize(width: 300.5, height: 534))
        for bounds in [actualDisplay, workArea, display, CGRect(x: 19, y: 16, width: 1711, height: 1069)] {
            for scale: CGFloat in [1, 2] {
                for aspect in [videoAspect, portrait, CGSize(width: 4, height: 3), CGSize(width: 21, height: 9)] {
                    let tile = PiPPlacement.topRightTile(of: bounds, aspect: aspect, backingScale: scale)
                    precondition(tile.maxX == bounds.maxX && tile.maxY == bounds.maxY)
                    precondition(PiPPlacement.topRightQuarter(of: bounds).contains(tile))
                    precondition(PiPPlacement.isTopRightTile(tile, in: bounds, aspect: aspect))
                    precondition(tile.width * scale == (tile.width * scale).rounded())
                    precondition(tile.height * scale == (tile.height * scale).rounded())
                }
            }
        }
        let body = CGRect(x: 8, y: 28, width: 1692, height: 1029)
        let header = CGRect(x: 8, y: 0, width: 1692, height: 72)
        precondition(PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [actualDisplay]))
        precondition(PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [header, body]))
        precondition(!PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [body]))
        precondition(!PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [header.insetBy(dx: 80, dy: 0), body]))
        precondition(!PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [header.offsetBy(dx: 0, dy: 25), body]))

        // The fullscreen Edge header ends at y=24 and its body starts at y=25.
        let edgeHeader = CGRect(x: 0, y: 0, width: 1710, height: 24)
        let edgeBody = CGRect(x: 0, y: 25, width: 1710, height: 1043)
        let isEdgeFullscreen = PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [edgeHeader, edgeBody])
        precondition(isEdgeFullscreen)
        let edgeTile = PiPPlacement.topRightTile(of: isEdgeFullscreen ? actualDisplay : workArea,
                                                aspect: videoAspect, backingScale: 2)
        precondition(edgeTile == widescreenTile)
        precondition(!PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [edgeBody]))
        let shortHeader = CGRect(x: 0, y: 0, width: 1710, height: 20)
        precondition(!PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [shortHeader, edgeBody]))
        // A second Edge profile exposes separate tab and address bars.
        let tabs = CGRect(x: 0, y: 0, width: 1710, height: 41)
        let address = CGRect(x: 0, y: 41, width: 1710, height: 40)
        let page = CGRect(x: 0, y: 81, width: 1710, height: 987)
        precondition(PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [page, tabs, address]))
        precondition(!PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [tabs, page]))
        let lowerHalf = CGRect(x: 0, y: 534, width: 1710, height: 534)
        precondition(!PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [lowerHalf, lowerHalf.offsetBy(dx: 0, dy: -534)]))

        // In Ghostty's fullscreen Space, macOS reported this square tile as
        // (1189, 24, 522, 522) in Quartz coordinates, one point past the right edge.
        let ghosttyHeader = CGRect(x: 0, y: 0, width: 1710, height: 72)
        let ghosttyBody = CGRect(x: 0, y: 28, width: 1710, height: 1040)
        precondition(PiPPlacement.coversFullscreenDisplay(actualDisplay, windows: [ghosttyHeader, ghosttyBody]))
        let squareAspect = CGSize(width: 1, height: 1)
        let squareSystemTile = CGRect(x: 1189, y: 522, width: 522, height: 522)
        precondition(PiPPlacement.isSystemTopRightTile(squareSystemTile, display: actualDisplay,
                                                       visibleFrame: workArea, aspect: squareAspect))
        let pushedTile = squareSystemTile.offsetBy(dx: 1, dy: 0)
        precondition(!PiPPlacement.isSystemTopRightTile(pushedTile, display: actualDisplay,
                                                        visibleFrame: workArea, aspect: squareAspect))
        let squareFullscreenTile = PiPPlacement.topRightTile(of: actualDisplay, aspect: squareAspect, backingScale: 2)
        precondition(squareFullscreenTile == CGRect(x: 1176, y: 534, width: 534, height: 534))

        let pushed = CGRect(x: -70, y: 640, width: 320, height: 180)
        let quartzDisplay = CGRect(x: -1920, y: -240, width: 1920, height: 1080)
        let pushedInQuartz = PiPPlacement.quartzFrame(pushed, screen: display, quartzScreen: quartzDisplay)
        precondition(pushedInQuartz == CGRect(x: -70, y: 260, width: 320, height: 180))
        precondition(PiPPlacement.hasVisibleArea(pushed, on: display))
        precondition(PiPPlacement.isPresented(pushedInQuartz, on: quartzDisplay, matching: pushedInQuartz))
        precondition(!PiPPlacement.isPresented(pushedInQuartz, on: quartzDisplay, matching: nil))
        let sliding = pushedInQuartz.offsetBy(dx: 20, dy: 0)
        precondition(!PiPPlacement.isPresented(sliding, on: quartzDisplay, matching: pushedInQuartz))
        let entirelyOutside = pushedInQuartz.offsetBy(dx: 70, dy: 0)
        precondition(!PiPPlacement.isPresented(entirelyOutside, on: quartzDisplay, matching: entirelyOutside))
        print("PASS aspect-constrained fullscreen tile, split fullscreen window, and off-display placement")
    }
}
