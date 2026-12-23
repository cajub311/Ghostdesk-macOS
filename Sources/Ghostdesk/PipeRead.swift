import Foundation

/// Runs a command and reads what it prints while it runs, so a lot of output cannot fill the pipes and stall it.
/// No thread waits for it, so commands that never end can't use them all up.
enum PipeRead {
    static func run(_ p: Process, _ done: @escaping (_ status: Int32, _ said: String, _ why: String) -> Void) throws {
        let pipes = [Pipe(), Pipe()], queue = DispatchQueue(label: "pipe read")
        var got = [[UInt8](), [UInt8]()], open = 2, status: Int32?, told = false // only touched on that queue
        func tell() {
            guard let status, !told else { return }
            told = true
            done(status, String(decoding: got[0], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), String(decoding: got[1], as: UTF8.self))
        }
        p.standardOutput = pipes[0]; p.standardError = pipes[1]
        p.terminationHandler = { p in
            let s = p.terminationStatus
            queue.async { status = s; if open == 0 { tell() } }
            // Something it left running can hold the pipes open for hours. Its own words are in by now.
            queue.asyncAfter(deadline: .now() + 2) { tell() }
        }
        try p.run()
        for (i, pipe) in pipes.enumerated() {
            let fd = pipe.fileHandleForReading.fileDescriptor
            let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            s.setEventHandler {
                var buf = [UInt8](repeating: 0, count: 65536)
                let n = read(fd, &buf, buf.count)
                if n < 0, errno == EINTR { return }
                // Read to the very end, even after it was told: closing early would end what it left running.
                if n > 0, !told { got[i] += buf[..<n] }
                if n <= 0 { s.cancel() }
                // One that prints without end must not fill the memory. Of errors the last ones count.
                if got[1].count > 200_000 { got[1].removeFirst(100_000) }
                if i == 0, !told, got[0].count > 8_000_000 { got[1] = Array("It printed too much, so it was stopped.".utf8); s.cancel() }
            }
            s.setCancelHandler { try? pipe.fileHandleForReading.close(); open -= 1; if open == 0 { tell() } }
            s.resume()
        }
    }
}
