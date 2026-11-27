import Darwin
import Foundation

public enum PastoIPCError: LocalizedError, Sendable {
    case socketPathTooLong(String)
    case serverUnavailable(String)
    case socketBindFailed(String)
    case ioFailed(String)
    case invalidPayload(String)

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return "Socket path exceeds Darwin sun_path limit: \(path)"
        case .serverUnavailable(let reason):
            return "Pasto IPC server unavailable: \(reason)"
        case .socketBindFailed(let reason):
            return "Failed to bind Pasto IPC socket: \(reason)"
        case .ioFailed(let reason):
            return "Pasto IPC I/O error: \(reason)"
        case .invalidPayload(let reason):
            return "Invalid Pasto IPC payload: \(reason)"
        }
    }
}

// MARK: - POSIX sockaddr_un Builder

private nonisolated func makeUnixSockAddr(path: String) throws -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)

    let utf8 = Array(path.utf8CString)
    let maxCapacity = MemoryLayout.size(ofValue: addr.sun_path)
    guard utf8.count <= maxCapacity else {
        throw PastoIPCError.socketPathTooLong(path)
    }

    withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
        utf8.withUnsafeBytes { srcBuf in
            rawBuf.copyMemory(from: srcBuf)
        }
    }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    return addr
}

private nonisolated func configureSocketNoSigPipe(_ fd: Int32) {
    var one: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
}

private nonisolated func configureSocketTimeouts(_ fd: Int32, sendSeconds: Int, recvSeconds: Int) {
    var snd = timeval(tv_sec: sendSeconds, tv_usec: 0)
    var rcv = timeval(tv_sec: recvSeconds, tv_usec: 0)
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &snd, socklen_t(MemoryLayout<timeval>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &rcv, socklen_t(MemoryLayout<timeval>.size))
}

private nonisolated func writeAllBytes(_ fd: Int32, data: Data) -> Bool {
    data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return true }
        var written = 0
        while written < rawBuffer.count {
            let n = Darwin.write(fd, base.advanced(by: written), rawBuffer.count - written)
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            if n == 0 { return false }
            written += n
        }
        return true
    }
}

private nonisolated func readLineData(_ fd: Int32, maxBytes: Int = 32 * 1024 * 1024) throws -> Data {
    var accumulated = Data()
    var chunk = [UInt8](repeating: 0, count: 16_384)

    while accumulated.count < maxBytes {
        let n = Darwin.read(fd, &chunk, chunk.count)
        if n < 0 {
            if errno == EINTR { continue }
            throw PastoIPCError.ioFailed(String(cString: strerror(errno)))
        }
        if n == 0 {
            break
        }
        if let newlineIndex = chunk[0..<n].firstIndex(of: 0x0A) {
            accumulated.append(contentsOf: chunk[0..<newlineIndex])
            break
        }
        accumulated.append(contentsOf: chunk[0..<n])
    }
    return accumulated
}

// MARK: - Unix Domain Socket IPC Server (Hosted inside Pasto.app)

public final class PastoIPCServer {
    public typealias RequestHandler = @MainActor (PastoIPCRequest) -> PastoIPCResponse

    public let socketPath: String
    private let handler: RequestHandler
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let acceptQueue = DispatchQueue(label: "com.pasto.ipc.accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(label: "com.pasto.ipc.clients", qos: .userInitiated, attributes: .concurrent)

    public init(socketURL: URL = PastoSocketPaths.defaultSocketURL(), handler: @escaping RequestHandler) {
        self.socketPath = socketURL.path
        self.handler = handler
    }

    public var isRunning: Bool {
        serverFD >= 0 && acceptSource != nil
    }

    public func start() throws {
        guard serverFD < 0 else { return }

        let parentDir = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        // Remove any stale socket left over from an unclean termination
        Darwin.unlink(socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw PastoIPCError.socketBindFailed(String(cString: strerror(errno)))
        }

        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        configureSocketNoSigPipe(fd)

        var addr = try makeUnixSockAddr(path: socketPath)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        guard bindResult == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw PastoIPCError.socketBindFailed(reason)
        }

        // Owner-only permissions (0600) so no other local user can inspect clipboard history
        _ = Darwin.chmod(socketPath, mode_t(S_IRUSR | S_IWUSR))

        guard Darwin.listen(fd, 16) == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            Darwin.unlink(socketPath)
            throw PastoIPCError.socketBindFailed(reason)
        }

        let currentFlags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK)

        self.serverFD = fd
        let handlerCopy = self.handler
        let ioQueue = self.clientQueue

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler {
            Self.drainAcceptLoop(serverFD: fd, clientQueue: ioQueue, handler: handlerCopy)
        }
        let pathToClean = socketPath
        source.setCancelHandler {
            Darwin.close(fd)
            Darwin.unlink(pathToClean)
        }
        self.acceptSource = source
        source.resume()
    }

    public func stop() {
        if let source = acceptSource {
            acceptSource = nil
            serverFD = -1
            source.cancel()
        } else if serverFD >= 0 {
            Darwin.close(serverFD)
            Darwin.unlink(socketPath)
            serverFD = -1
        }
    }

    deinit {
        if let source = acceptSource {
            source.cancel()
        }
    }

    private nonisolated static func drainAcceptLoop(
        serverFD: Int32,
        clientQueue: DispatchQueue,
        handler: @escaping RequestHandler
    ) {
        while true {
            let clientFD = Darwin.accept(serverFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            _ = fcntl(clientFD, F_SETFD, FD_CLOEXEC)
            // Ensure accepted client socket runs in blocking mode with safe timeouts
            let flags = fcntl(clientFD, F_GETFL, 0)
            _ = fcntl(clientFD, F_SETFL, flags & ~O_NONBLOCK)
            configureSocketNoSigPipe(clientFD)
            configureSocketTimeouts(clientFD, sendSeconds: 5, recvSeconds: 5)

            clientQueue.async {
                handleClientConnection(clientFD: clientFD, handler: handler)
            }
        }
    }

    private nonisolated static func handleClientConnection(
        clientFD: Int32,
        handler: @escaping RequestHandler
    ) {
        let request: PastoIPCRequest
        do {
            let lineData = try readLineData(clientFD)
            guard !lineData.isEmpty else {
                Darwin.close(clientFD)
                return
            }
            request = try PastoIPCCodec.makeDecoder().decode(PastoIPCRequest.self, from: lineData)
        } catch {
            let errResp = PastoIPCResponse.failure("Malformed IPC request: \(error.localizedDescription)")
            writeResponseAndClose(clientFD: clientFD, response: errResp)
            return
        }

        DispatchQueue.main.async {
            let response = handler(request)
            DispatchQueue.global(qos: .userInitiated).async {
                writeResponseAndClose(clientFD: clientFD, response: response)
            }
        }
    }

    private nonisolated static func writeResponseAndClose(clientFD: Int32, response: PastoIPCResponse) {
        defer { Darwin.close(clientFD) }
        guard var encoded = try? PastoIPCCodec.makeEncoder().encode(response) else { return }
        encoded.append(0x0A)
        _ = writeAllBytes(clientFD, data: encoded)
    }
}

// MARK: - Unix Domain Socket IPC Client (Used by `pasto` CLI)

public enum PastoIPCClient {
    public nonisolated static func send(
        _ request: PastoIPCRequest,
        socketURL: URL = PastoSocketPaths.defaultSocketURL()
    ) throws -> PastoIPCResponse {
        let path = socketURL.path
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw PastoIPCError.serverUnavailable(String(cString: strerror(errno)))
        }
        defer { Darwin.close(fd) }

        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        configureSocketNoSigPipe(fd)
        configureSocketTimeouts(fd, sendSeconds: 3, recvSeconds: 8)

        var addr = try makeUnixSockAddr(path: path)
        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        guard connectResult == 0 else {
            throw PastoIPCError.serverUnavailable(String(cString: strerror(errno)))
        }

        var payload = try PastoIPCCodec.makeEncoder().encode(request)
        payload.append(0x0A)

        guard writeAllBytes(fd, data: payload) else {
            throw PastoIPCError.ioFailed("Failed to write IPC request")
        }
        _ = Darwin.shutdown(fd, SHUT_WR)

        let responseData = try readLineData(fd)
        guard !responseData.isEmpty else {
            throw PastoIPCError.invalidPayload("Empty response from Pasto IPC server")
        }

        return try PastoIPCCodec.makeDecoder().decode(PastoIPCResponse.self, from: responseData)
    }
}
