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
        print("PASS fullscreen tile, intentional overhang, and off-display recovery geometry")
    }
}
