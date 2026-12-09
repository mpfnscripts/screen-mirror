import Foundation
import Darwin

/// Tiny TCP server bound to 127.0.0.1 on the iPhone.
/// The PC reaches it through Apple's USB multiplexer (usbmuxd / Apple Mobile
/// Device Service), so traffic goes over the cable, not Wi-Fi, and no
/// Local Network permission is needed.
///
/// Wire format, repeated: [4-byte big-endian length][JPEG bytes]
final class FrameServer {
    enum ServerError: Error { case socket(String) }

    private let port: UInt16
    private let lock = NSLock()
    private let sendQueue = DispatchQueue(label: "phonemirror.send", qos: .userInitiated)

    private var listenFD: Int32 = -1
    private var clientFD: Int32 = -1
    private var running = false
    private var sending = false
    private var latestFrame: Data?

    init(port: UInt16) { self.port = port }

    var isBusy: Bool { lock.lock(); defer { lock.unlock() }; return sending }
    var hasClient: Bool { lock.lock(); defer { lock.unlock() }; return clientFD >= 0 }

    func start() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ServerError.socket("socket() failed: \(errno)") }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { close(fd); throw ServerError.socket("bind() failed: \(errno)") }
        guard listen(fd, 4) == 0 else { close(fd); throw ServerError.socket("listen() failed: \(errno)") }

        lock.lock()
        listenFD = fd
        running = true
        lock.unlock()

        let t = Thread { [weak self] in self?.acceptLoop(fd) }
        t.name = "phonemirror.accept"
        t.start()
    }

    func stop() {
        lock.lock()
        running = false
        let l = listenFD, c = clientFD
        listenFD = -1
        clientFD = -1
        lock.unlock()
        if l >= 0 { shutdown(l, SHUT_RDWR); close(l) }
        if c >= 0 { retire(c) }
    }

    /// Hand over a freshly encoded frame. Dropped if the previous one is still sending.
    func submit(frame: Data) {
        lock.lock()
        latestFrame = frame
        guard clientFD >= 0, !sending else { lock.unlock(); return }
        sending = true
        let fd = clientFD
        lock.unlock()
        sendQueue.async { [weak self] in self?.send(frame, to: fd) }
    }

    // MARK: - Private

    private func acceptLoop(_ fd: Int32) {
        while true {
            let c = accept(fd, nil, nil)
            lock.lock()
            let stillRunning = running
            lock.unlock()
            if !stillRunning { if c >= 0 { close(c) }; return }
            if c < 0 { usleep(100_000); continue }

            var one: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))

            // Newest viewer wins; drop any previous one.
            lock.lock()
            let old = clientFD
            clientFD = c
            let frame = latestFrame
            let canSend = !sending
            if frame != nil && canSend { sending = true }
            lock.unlock()
            if old >= 0 { retire(old) }

            if let frame = frame, canSend {
                sendQueue.async { [weak self] in self?.send(frame, to: c) }
            }
        }
    }

    /// Shut a client socket down now, but close it on the send queue so the fd number
    /// can't be reused while a write to it is still in flight.
    private func retire(_ fd: Int32) {
        shutdown(fd, SHUT_RDWR)
        sendQueue.async { close(fd) }
    }

    private func send(_ frame: Data, to fd: Int32) {
        var header = UInt32(frame.count).bigEndian
        let headerData = Data(bytes: &header, count: 4)
        let ok = writeAll(fd, headerData) && writeAll(fd, frame)

        lock.lock()
        sending = false
        if !ok && clientFD == fd {
            clientFD = -1
            lock.unlock()
            close(fd)
            return
        }
        lock.unlock()
    }

    private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n > 0 { offset += n; continue }
                if n < 0 && errno == EINTR { continue }
                return false
            }
            return true
        }
    }
}
