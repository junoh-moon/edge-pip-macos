import Darwin
import Foundation

@main struct MediaConnections {
    @MainActor static func main() async throws {
        let path = "/tmp/edgepip-\(UUID().uuidString).sock"
        let link = MediaLink()
        precondition(link.start(socketAt: path))
        defer { link.stop() }

        func connect() -> Int32 {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            precondition(fd >= 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8CString.map { UInt8(bitPattern: $0) }) }
            let length = socklen_t(MemoryLayout<sockaddr_un>.size)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, length) }
            }
            precondition(result == 0)
            return fd
        }

        func sendState(_ time: Int, on fd: Int32) throws {
            let state = try JSONSerialization.data(withJSONObject: [
                "type": "state", "time": time, "paused": false, "muted": false, "volume": 1, "ordinaryPiP": true
            ])
            var length = UInt32(state.count).littleEndian
            var packet = Data(bytes: &length, count: 4)
            packet.append(state)
            precondition(packet.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == packet.count)
        }

        func expect(_ condition: () -> Bool) async throws {
            for _ in 0..<100 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            preconditionFailure("Timed out waiting for media relay")
        }

        let first = connect()
        try sendState(1, on: first)
        try await expect { link.state?.time == 1 }
        let second = connect()
        try await expect {
            var byte: UInt8 = 0
            return recv(second, &byte, 1, MSG_DONTWAIT) == 0
        }
        close(second)
        try sendState(2, on: first)
        try await expect { link.state?.time == 2 }
        close(first)
        try await expect { !link.hasPlayerConnection }

        let retry = connect()
        defer { close(retry) }
        try sendState(3, on: retry)
        try await expect { link.state?.time == 3 }
        print("PASS active PiP stays connected while another relay waits")
    }
}
