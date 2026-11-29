import Foundation

struct CaptureWatchdog {
    enum Recovery { case reconnect, restoreNative }

    private var previousTime: Double?
    private var lastAdvance: TimeInterval?
    private var advancingSince: TimeInterval?

    private var firstFrame: TimeInterval?
    private(set) var lastFrame: TimeInterval?
    private var pendingSpace: TimeInterval?
    private var lastReconnect: TimeInterval?
    private var awaitingFrames = false

    mutating func recordFrame(at now: TimeInterval) {
        if firstFrame == nil { firstFrame = now }
        lastFrame = now
        if let firstFrame, now - firstFrame >= 2 { awaitingFrames = false }
    }

    mutating func spaceChanged(at now: TimeInterval) {
        pendingSpace = now
    }

    // Recover faster when callbacks stop. Repeated idle callbacks can also
    // come from an Edge window whose surface is no longer being updated.
    mutating func recovery(mediaTime: Double, paused: Bool, now: TimeInterval,
                           lastOutput: TimeInterval, starting: Bool) -> Recovery? {
        if let pendingSpace, let lastFrame, lastFrame >= pendingSpace { self.pendingSpace = nil }
        let handoff = lastFrame == nil || starting ? nil : pendingSpace
        let deadline: TimeInterval
        if starting {
            deadline = lastOutput + 8
        } else if let handoff {
            deadline = handoff + 0.55
        } else {
            deadline = min(lastOutput + 2, (lastFrame ?? lastOutput) + 8)
        }
        guard playbackHasAdvanced(mediaTime: mediaTime, paused: paused, now: now,
                                  since: handoff != nil ? 0.55 : 2),
              now >= deadline else { return nil }
        // A reconnect may get one snapshot of the same frozen surface.
        if lastFrame == nil || (handoff == nil && awaitingFrames) { return .restoreNative }
        if handoff == nil, let lastReconnect, now - lastReconnect < 15 { return nil }
        pendingSpace = nil
        lastReconnect = now
        return .reconnect
    }

    // Preserve only retry throttling when a new stream takes over the surface.
    func replacement() -> CaptureWatchdog {
        var next = CaptureWatchdog()
        next.lastReconnect = lastReconnect
        next.awaitingFrames = true
        return next
    }

    // Poll the browser's reported clock. A single seek or a stale "playing"
    // state during buffering is insufficient evidence that frames are due.
    private mutating func playbackHasAdvanced(mediaTime: Double, paused: Bool, now: TimeInterval,
                                              since duration: TimeInterval) -> Bool {
        defer { previousTime = paused ? nil : mediaTime }
        guard !paused, let previousTime, mediaTime >= previousTime else {
            advancingSince = nil
            lastAdvance = nil
            return false
        }
        if let lastAdvance, now - lastAdvance > 1.5 { advancingSince = nil }
        guard mediaTime > previousTime else { return false }
        lastAdvance = now
        if advancingSince == nil { advancingSince = now }
        return now - (advancingSince ?? now) >= duration
    }
}
