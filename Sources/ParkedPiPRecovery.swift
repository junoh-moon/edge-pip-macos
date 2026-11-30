import CoreGraphics
import Foundation
import os

enum ParkedPiPRecovery {
    static func sourceRecord(in rows: [[String: Any]], pid: pid_t, id: CGWindowID) -> [String: Any]? {
        let layer = Int(CGWindowLevelForKey(.floatingWindow))
        return rows.first {
            $0[kCGWindowNumber as String] as? UInt32 == id
                && $0[kCGWindowOwnerPID as String] as? pid_t == pid
                && $0[kCGWindowLayer as String] as? Int == layer
        }
    }

    static func run(park: () -> Bool, restore: () -> Bool, body: (() -> Bool) -> Int32) -> Int32 {
        // A normal termination must let this process put its parked window back.
        let stopping = OSAllocatedUnfairLock(initialState: false)
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        signal(SIGTERM, SIG_IGN)
        termination.setEventHandler { stopping.withLock { $0 = true } }
        termination.resume()
        defer { termination.cancel() }
        defer {
            for attempt in 0..<3 {
                if restore() { break }
                if attempt < 2 { Thread.sleep(forTimeInterval: 0.1) }
            }
        }

        // An AX timeout does not prove the initial move had no effect.
        guard park() else { return 3 }
        return body { stopping.withLock { $0 } }
    }
}
