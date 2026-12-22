import Foundation

/// Reads both pipes while the command runs, so a lot of output cannot fill them and stall it.
enum PipeRead {
    static func both(_ p: Process, out: Pipe, err: Pipe, _ done: @escaping (Int32, String, String) -> Void) {
        out.fileHandleForWriting.closeFile()
        err.fileHandleForWriting.closeFile()
        let group = DispatchGroup(), box = Box()
        func take(_ h: FileHandle, _ put: @escaping (Data) -> Void) {
            group.enter()
            DispatchQueue.global().async { put(h.readDataToEndOfFile()); group.leave() }
        }
        take(out.fileHandleForReading) { box.said = $0 }
        take(err.fileHandleForReading) { box.why = $0 }
        group.notify(queue: .global()) {
            p.waitUntilExit()
            done(p.terminationStatus,
                 String(decoding: box.said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                 String(decoding: box.why, as: UTF8.self))
        }
    }
    private final class Box { var said = Data(), why = Data() }
}
