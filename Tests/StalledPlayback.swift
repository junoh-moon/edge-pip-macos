import Foundation

// Run without a WindowServer or screen-recording permission.
@main struct StalledPlayback {
    static func main() {
        var watchdog = CaptureWatchdog()
        var output: TimeInterval = 0
        func check(_ now: Double, _ media: Double, paused: Bool = false) -> CaptureWatchdog.Recovery? {
            watchdog.recovery(mediaTime: media, paused: paused, now: now, lastOutput: output, starting: false)
        }
        func record(_ now: TimeInterval) {
            output = now
            watchdog.recordFrame(at: now)
        }

        // The existing stream first renders normally, then goes silent while the
        // browser keeps reporting playback. No Space change or error is supplied.
        for tick in 0...20 {
            let now = Double(tick) / 4
            if now <= 3 { record(now) }
            precondition(check(now, now) == (now >= 5 ? .reconnect : nil))
        }
        record(5.25)
        precondition(check(5.25, 5.25) == nil)

        // A seek during pause, a buffering clock, and a single update after a
        // long gap must not trigger recovery based on the old progress.
        precondition(check(8, 40, paused: true) == nil)
        precondition(check(9, 40) == nil)
        precondition(check(10, 41) == nil)
        precondition(check(11, 41) == nil)
        precondition(check(12, 41) == nil)
        precondition(check(20, 80) == nil)
        precondition(check(20.25, 0) == nil)

        // A fresh stream has its own grace period even when the surface still
        // shows the old stream's final image. Healthy idle output also counts.
        watchdog = CaptureWatchdog()
        output = 0
        for tick in 0...9 {
            let now = 50 + Double(tick) / 4
            precondition(check(now, now) == (tick == 9 ? .restoreNative : nil))
        }
        for tick in 0...20 {
            let now = 53 + Double(tick) / 4
            output = now
            if tick == 0 { record(now) }
            precondition(check(now, now) == nil)
        }

        // Idle callbacks buy time for a static scene. They must not mask a
        // frozen image indefinitely while Edge continues playing.
        watchdog = CaptureWatchdog()
        record(60)
        for tick in 0...32 {
            let now = 60 + Double(tick) / 4
            output = now
            precondition(check(now, now) == (tick == 32 ? .reconnect : nil))
        }
        watchdog = watchdog.replacement()
        record(68.25)
        for tick in 1...33 {
            let now = 68 + Double(tick) / 4
            output = now
            precondition(check(now, now) == (tick == 33 ? .restoreNative : nil))
        }
        watchdog = watchdog.replacement()
        for tick in 1...60 {
            let now = 68 + Double(tick) / 4
            if tick <= 9 { record(now) }
            output = now
            precondition(check(now, now) == (tick == 60 ? .reconnect : nil))
        }
        watchdog = CaptureWatchdog()
        record(85)
        for tick in 0...40 {
            let now = 85 + Double(tick) / 4
            output = now
            precondition(check(now, 85) == nil)
        }

        // Bound startup even if ScreenCaptureKit never returns a stream.
        watchdog = CaptureWatchdog()
        for tick in 0...32 {
            let now = 90 + Double(tick) / 4
            let recover = watchdog.recovery(mediaTime: now, paused: false, now: now,
                                            lastOutput: 90, starting: true)
            precondition(recover == (tick == 32 ? .restoreNative : nil))
        }

        watchdog = CaptureWatchdog()
        for switchTime in [100.0, 104.0] {
            record(switchTime - 0.1)
            watchdog.spaceChanged(at: switchTime)
            // Stay paused well past the former two-second handoff window.
            for tick in 0...12 {
                let t = switchTime + Double(tick) / 4
                output = t
                precondition(check(t, t, paused: tick < 8) == (tick == 12 ? .reconnect : nil))
            }
            watchdog = watchdog.replacement()
        }
        print("PASS silent and idle stalls, delayed startup, pause, buffering, seek, and Space transitions")
    }
}
