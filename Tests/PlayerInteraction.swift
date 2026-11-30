import AppKit
import AVFoundation

private final class DragPanel: NSPanel {
    var dragEvents: [NSEvent] = []

    override func performDrag(with event: NSEvent) {
        dragEvents.append(event)
    }
}

@main struct PlayerInteraction {
    @MainActor static func main() {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let window = DragPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        let view = VideoView(frame: frame)
        window.contentView = view
        view.isTopRightTiled = true
        precondition(view.video.videoGravity == .resizeAspectFill && view.layer?.cornerRadius == 0)
        view.isTopRightTiled = false
        precondition(view.video.videoGravity == .resizeAspect && view.layer?.cornerRadius == 11)
        var actions: [String] = []
        view.command = { action, _ in actions.append(action) }

        func event(_ type: NSEvent.EventType, x: CGFloat = 160, y: CGFloat = 90) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                               clickCount: 1, pressure: 0)!
        }
        func media(paused: Bool) -> MediaState {
            MediaState(["time": 12.0, "paused": paused, "muted": false, "volume": 0.5, "ordinaryPiP": true])!
        }

        view.update(media(paused: false))
        view.mouseDown(with: event(.leftMouseDown))
        precondition(actions.isEmpty && window.dragEvents.isEmpty)
        view.mouseDragged(with: event(.leftMouseDragged, x: 161))
        view.mouseUp(with: event(.leftMouseUp, x: 161))
        precondition(actions == ["pause"] && window.dragEvents.isEmpty)

        view.update(media(paused: true))
        view.mouseDown(with: event(.leftMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
        precondition(actions == ["pause", "play"])

        let press = event(.leftMouseDown)
        view.mouseDown(with: press)
        view.mouseDragged(with: event(.leftMouseDragged, x: 180))
        view.mouseUp(with: event(.leftMouseUp, x: 180))
        precondition(actions == ["pause", "play"] && window.dragEvents == [press])

        view.showWindowControls()
        view.mouseDown(with: event(.leftMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
        precondition(actions == ["pause", "play"])
        print("PASS click toggles playback, native drag keeps original event, and missing video ignores clicks")
    }
}
