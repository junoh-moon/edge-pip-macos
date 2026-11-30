import CoreGraphics
import Foundation

@main struct ParkedPiPRecoveryTests {
    static func main() throws {
        if CommandLine.arguments.last == "--signal-child" {
            testTermination()
            return
        }

        let pid: pid_t = 200
        let id: CGWindowID = 41
        let hidden: [String: Any] = [
            kCGWindowNumber as String: id,
            kCGWindowOwnerPID as String: pid,
            kCGWindowLayer as String: Int(CGWindowLevelForKey(.floatingWindow)),
            kCGWindowAlpha as String: 0.0
        ]
        var otherOwner = hidden
        otherOwner[kCGWindowOwnerPID as String] = pid + 1
        precondition(ParkedPiPRecovery.sourceRecord(in: [otherOwner], pid: pid, id: id) == nil)
        precondition(ParkedPiPRecovery.sourceRecord(in: [hidden], pid: pid, id: id) != nil)

        let originalX = 450
        let parkedX = 5806
        var x = originalX
        let result = ParkedPiPRecovery.run(park: {
            x = parkedX
            return false // Accessibility reported a timeout after moving the window.
        }, restore: {
            guard ParkedPiPRecovery.sourceRecord(in: [hidden], pid: pid, id: id) != nil else { return false }
            x = originalX
            return true
        }) { _ in
            preconditionFailure("A timed-out park must go directly to recovery")
        }
        precondition(result == 3 && x == originalX)

        var attempts = 0
        precondition(ParkedPiPRecovery.run(park: {
            x = parkedX
            return true
        }, restore: {
            attempts += 1
            if attempts == 2 { x = originalX }
            return x == originalX
        }) { _ in 0 } == 0)
        precondition(attempts == 2 && x == originalX)

        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--signal-child"]
        try child.run()
        child.waitUntilExit()
        precondition(child.terminationReason == .exit && child.terminationStatus == 0)
        print("PASS parked PiP recovery on hidden metadata, AX timeout, restore retry and SIGTERM")
    }

    static func testTermination() {
        var restored = false
        let result = ParkedPiPRecovery.run(park: { true }, restore: {
            restored = true
            return true
        }) { stopping in
            precondition(kill(getpid(), SIGTERM) == 0)
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while !stopping() && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            return stopping() ? 0 : 1
        }
        precondition(result == 0 && restored)
    }
}
