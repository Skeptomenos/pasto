import Combine
import Darwin
import Foundation

// MARK: - Live Observable Status (Used by Pasto Settings UI)

@MainActor
public final class PastoMCPHTTPStatusStore: ObservableObject {
    public static let shared = PastoMCPHTTPStatusStore()

    @Published public var isRunning: Bool = false
    @Published public var activeEndpoint: String?
    @Published public var bindHost: String = "127.0.0.1"
    @Published public var boundPort: Int = 19845
    @Published public var lastError: String?

    private init() {}
}

// MARK: - Zero-Dependency MCP Streamable HTTP Server

/// Implements the Model Context Protocol (MCP) **Streamable HTTP** transport (`POST /mcp`, `GET /mcp`, `DELETE /mcp`)
/// directly inside `Pasto.app` (or standalone via `pasto mcp --http`) over POSIX IPv4 TCP sockets.
///
/// Key properties:
/// - **Single shared server**: All local and tunneled coding agent sessions share one lightweight listener inside `Pasto.app` (zero `stdio` child processes per session).
/// - **Tunnel & Tailscale ready**: Stateless JSON-RPC `POST /mcp` requests work seamlessly across SSH port forwards (`ssh -R` / `ssh -L`), Tailscale (`tailscale serve` or `0.0.0.0` bind), and reconnects without session drops.
/// - **No Bearer token required**: Frictionless local/tunneled access, while blocking untrusted browser `Origin` headers (`403 Forbidden`) per the MCP Streamable HTTP DNS-rebinding security requirement.
public final class PastoMCPHTTPServer {
    public static let defaultPort: Int = 19845

    public let host: String
    public private(set) var port: Int
    private let socketURL: URL
    private let dispatcher: (@MainActor (PastoIPCRequest) -> PastoIPCResponse)?

    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let acceptQueue = DispatchQueue(label: "com.pasto.mcp.http.accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(label: "com.pasto.mcp.http.clients", qos: .userInitiated, attributes: .concurrent)

    public init(
        host: String = "127.0.0.1",
        port: Int = PastoMCPHTTPServer.defaultPort,
        socketURL: URL = PastoSocketPaths.defaultSocketURL(),
        dispatcher: (@MainActor (PastoIPCRequest) -> PastoIPCResponse)? = nil
    ) {
        self.host = host
        self.port = port
        self.socketURL = socketURL
        self.dispatcher = dispatcher
    }

    public var isRunning: Bool {
        serverFD >= 0 && acceptSource != nil
    }

    public var endpointURLString: String {
        let displayHost = (host == "0.0.0.0") ? "127.0.0.1" : host
        return "http://\(displayHost):\(port)/mcp"
    }

    public func start() throws {
        guard serverFD < 0 else { return }

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw PastoIPCError.socketBindFailed(String(cString: strerror(errno)))
        }

        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian

        if host == "0.0.0.0" || host == "*" {
            addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)
        } else {
            var parsedAddr = in_addr()
            let targetHost = (host == "localhost") ? "127.0.0.1" : host
            guard inet_pton(AF_INET, targetHost, &parsedAddr) == 1 else {
                Darwin.close(fd)
                throw PastoIPCError.socketBindFailed("Invalid IPv4 bind address '\(host)'")
            }
            addr.sin_addr = parsedAddr
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw PastoIPCError.socketBindFailed("Port \(port): \(reason)")
        }

        // Read back actual assigned port (supports port == 0 in unit tests)
        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &boundLen)
            }
        }
        if nameRes == 0 {
            self.port = Int(UInt16(bigEndian: boundAddr.sin_port))
        }

        guard Darwin.listen(fd, 64) == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw PastoIPCError.socketBindFailed(reason)
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        self.serverFD = fd
        let sockURL = self.socketURL
        let customDispatcher = self.dispatcher
        let activePort = self.port
        let activeHost = self.host
        let ioQueue = self.clientQueue

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler {
            Self.drainAcceptLoop(
                serverFD: fd,
                clientQueue: ioQueue,
                host: activeHost,
                port: activePort,
                socketURL: sockURL,
                dispatcher: customDispatcher
            )
        }
        source.setCancelHandler {
            Darwin.close(fd)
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
            serverFD = -1
        }
    }

    deinit {
        if let source = acceptSource {
            source.cancel()
        }
    }

    // MARK: - Connection Accept & HTTP Handling

    private nonisolated static func drainAcceptLoop(
        serverFD: Int32,
        clientQueue: DispatchQueue,
        host: String,
        port: Int,
        socketURL: URL,
        dispatcher: (@MainActor (PastoIPCRequest) -> PastoIPCResponse)?
    ) {
        while true {
            let clientFD = Darwin.accept(serverFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            _ = fcntl(clientFD, F_SETFD, FD_CLOEXEC)
            let flags = fcntl(clientFD, F_GETFL, 0)
            _ = fcntl(clientFD, F_SETFL, flags & ~O_NONBLOCK)

            var yes: Int32 = 1
            _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            var snd = timeval(tv_sec: 10, tv_usec: 0)
            var rcv = timeval(tv_sec: 10, tv_usec: 0)
            _ = setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &snd, socklen_t(MemoryLayout<timeval>.size))
            _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &rcv, socklen_t(MemoryLayout<timeval>.size))

            clientQueue.async {
                handleHTTPConnection(
                    clientFD: clientFD,
                    host: host,
                    port: port,
                    socketURL: socketURL,
                    dispatcher: dispatcher
                )
            }
        }
    }

    private struct ParsedHTTPRequest: Sendable {
        let method: String
        let path: String
        let headers: [String: String] // lowercased header names
        let body: Data
    }

    private struct RawHTTPResponse: Sendable {
        let statusCode: Int
        let reasonPhrase: String
        var headers: [(String, String)]
        let body: Data
    }

    private nonisolated static func handleHTTPConnection(
        clientFD: Int32,
        host: String,
        port: Int,
        socketURL: URL,
        dispatcher: (@MainActor (PastoIPCRequest) -> PastoIPCResponse)?
    ) {
        guard let req = readHTTPRequest(clientFD: clientFD) else {
            Darwin.close(clientFD)
            return
        }

        // 1. Browser DNS-Rebinding Protection (MCP Streamable HTTP Spec):
        // Non-browser agents send no Origin header (allowed). Localhost origins are allowed.
        // External web page origins are rejected with 403 Forbidden.
        if let origin = req.headers["origin"], !isAllowedOrigin(origin) {
            let forbidden = RawHTTPResponse(
                statusCode: 403,
                reasonPhrase: "Forbidden",
                headers: [("Content-Type", "application/json")],
                body: Data(#"{"error":"Forbidden Origin"}"#.utf8)
            )
            writeHTTPResponseAndClose(clientFD: clientFD, response: forbidden)
            return
        }

        let cleanPath = req.path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? req.path

        // 2. Health endpoint (`GET /health`)
        if cleanPath == "/health" && req.method == "GET" {
            let displayHost = (host == "0.0.0.0") ? "127.0.0.1" : host
            let payload = """
            {"ok":true,"service":"pasto-mcp","transport":"streamable-http","version":"0.5.5","endpoint":"http://\(displayHost):\(port)/mcp"}
            """
            let ok = RawHTTPResponse(
                statusCode: 200,
                reasonPhrase: "OK",
                headers: [("Content-Type", "application/json")],
                body: Data(payload.utf8)
            )
            writeHTTPResponseAndClose(clientFD: clientFD, response: ok)
            return
        }

        // 3. Route check (`/mcp` or `/`)
        guard cleanPath == "/mcp" || cleanPath == "/mcp/" || cleanPath == "/" else {
            let notFound = RawHTTPResponse(
                statusCode: 404,
                reasonPhrase: "Not Found",
                headers: [("Content-Type", "application/json")],
                body: Data(#"{"error":"Not Found. Use POST /mcp"}"#.utf8)
            )
            writeHTTPResponseAndClose(clientFD: clientFD, response: notFound)
            return
        }

        switch req.method {
        case "OPTIONS":
            let resp = RawHTTPResponse(
                statusCode: 204,
                reasonPhrase: "No Content",
                headers: [("Allow", "POST, GET, DELETE, OPTIONS")],
                body: Data()
            )
            writeHTTPResponseAndClose(clientFD: clientFD, response: resp)

        case "DELETE":
            // Streamable HTTP session close
            let resp = RawHTTPResponse(
                statusCode: 200,
                reasonPhrase: "OK",
                headers: [],
                body: Data()
            )
            writeHTTPResponseAndClose(clientFD: clientFD, response: resp)

        case "GET":
            // Per MCP Streamable HTTP spec: return 405 Method Not Allowed when server does not push unsolicited background SSE streams
            let resp = RawHTTPResponse(
                statusCode: 405,
                reasonPhrase: "Method Not Allowed",
                headers: [
                    ("Allow", "POST, DELETE, OPTIONS"),
                    ("Content-Type", "application/json")
                ],
                body: Data(#"{"error":"Method Not Allowed: Pasto uses stateless POST /mcp responses"}"#.utf8)
            )
            writeHTTPResponseAndClose(clientFD: clientFD, response: resp)

        case "POST":
            let incomingSessionID = req.headers["mcp-session-id"]
            let incomingProtocolHeader = req.headers["mcp-protocol-version"]
            let acceptHeader = (req.headers["accept"] ?? "").lowercased()
            let prefersSSEOnly = acceptHeader.contains("text/event-stream")
                && !acceptHeader.contains("application/json")
                && !acceptHeader.contains("*/*")

            let bodyCopy = req.body
            DispatchQueue.main.async {
                let outcome = PastoMCPServer.handleHTTPPayload(
                    bodyCopy,
                    defaultProtocolVersion: PastoMCPServer.defaultHTTPProtocolVersion,
                    socketURL: socketURL,
                    dispatcher: dispatcher
                )

                DispatchQueue.global(qos: .userInitiated).async {
                    var respHeaders: [(String, String)] = []
                    let sessionID = incomingSessionID ?? (outcome.isInitialize ? UUID().uuidString.lowercased() : nil)
                    if let sessionID {
                        respHeaders.append(("Mcp-Session-Id", sessionID))
                    }
                    let protoVer = outcome.negotiatedProtocolVersion ?? incomingProtocolHeader ?? PastoMCPServer.defaultHTTPProtocolVersion
                    respHeaders.append(("MCP-Protocol-Version", protoVer))

                    if outcome.isNotificationOnly {
                        let accepted = RawHTTPResponse(
                            statusCode: 202,
                            reasonPhrase: "Accepted",
                            headers: respHeaders,
                            body: Data()
                        )
                        writeHTTPResponseAndClose(clientFD: clientFD, response: accepted)
                        return
                    }

                    let jsonString = outcome.responseJSON ?? #"{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Parse error"}}"#
                    if prefersSSEOnly {
                        respHeaders.append(("Content-Type", "text/event-stream"))
                        respHeaders.append(("Cache-Control", "no-cache"))
                        let ssePayload = "event: message\ndata: \(jsonString)\n\n"
                        let okSSE = RawHTTPResponse(
                            statusCode: outcome.isParseError ? 400 : 200,
                            reasonPhrase: outcome.isParseError ? "Bad Request" : "OK",
                            headers: respHeaders,
                            body: Data(ssePayload.utf8)
                        )
                        writeHTTPResponseAndClose(clientFD: clientFD, response: okSSE)
                    } else {
                        respHeaders.append(("Content-Type", "application/json"))
                        let okJSON = RawHTTPResponse(
                            statusCode: outcome.isParseError ? 400 : 200,
                            reasonPhrase: outcome.isParseError ? "Bad Request" : "OK",
                            headers: respHeaders,
                            body: Data(jsonString.utf8)
                        )
                        writeHTTPResponseAndClose(clientFD: clientFD, response: okJSON)
                    }
                }
            }

        default:
            let resp = RawHTTPResponse(
                statusCode: 405,
                reasonPhrase: "Method Not Allowed",
                headers: [("Allow", "POST, DELETE, OPTIONS")],
                body: Data()
            )
            writeHTTPResponseAndClose(clientFD: clientFD, response: resp)
        }
    }

    private nonisolated static func isAllowedOrigin(_ origin: String) -> Bool {
        let trimmed = origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty || trimmed == "null" {
            return false
        }
        guard let url = URL(string: trimmed), let host = url.host?.lowercased() else {
            return false
        }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    // MARK: - Minimal HTTP/1.1 Reader & Writer (Content-Length + Chunked + 100-Continue)

    private nonisolated static func readHTTPRequest(clientFD: Int32, maxBodyBytes: Int = 32 * 1024 * 1024) -> ParsedHTTPRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        let headerDelimiter = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n

        var headerEndRange: Range<Data.Index>?
        while headerEndRange == nil && buffer.count < 65_536 {
            let n = Darwin.read(clientFD, &chunk, chunk.count)
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            buffer.append(contentsOf: chunk[0..<n])
            headerEndRange = buffer.range(of: headerDelimiter)
        }

        guard let delimiterRange = headerEndRange,
              let headerString = String(data: buffer.subdata(in: 0..<delimiterRange.lowerBound), encoding: .utf8) else {
            return nil
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        if let expect = headers["expect"]?.lowercased(), expect.contains("100-continue") {
            let cont = Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)
            _ = sendAll(clientFD, data: cont)
        }

        var bodyBytes = buffer.subdata(in: delimiterRange.upperBound..<buffer.endIndex)

        if let te = headers["transfer-encoding"]?.lowercased(), te.contains("chunked") {
            while !containsChunkedTerminator(bodyBytes) && bodyBytes.count < maxBodyBytes {
                let n = Darwin.read(clientFD, &chunk, chunk.count)
                if n < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if n == 0 { break }
                bodyBytes.append(contentsOf: chunk[0..<n])
            }
            bodyBytes = decodeChunkedBody(bodyBytes)
        } else if let clStr = headers["content-length"], let contentLength = Int(clStr), contentLength > 0 {
            guard contentLength <= maxBodyBytes else { return nil }
            while bodyBytes.count < contentLength {
                let n = Darwin.read(clientFD, &chunk, min(chunk.count, contentLength - bodyBytes.count))
                if n < 0 {
                    if errno == EINTR { continue }
                    return nil
                }
                if n == 0 { break }
                bodyBytes.append(contentsOf: chunk[0..<n])
            }
            if bodyBytes.count > contentLength {
                bodyBytes = bodyBytes.prefix(contentLength)
            }
        }

        return ParsedHTTPRequest(method: method, path: path, headers: headers, body: bodyBytes)
    }

    private nonisolated static func containsChunkedTerminator(_ data: Data) -> Bool {
        data.range(of: Data("0\r\n\r\n".utf8)) != nil
    }

    private nonisolated static func decodeChunkedBody(_ raw: Data) -> Data {
        var result = Data()
        var index = raw.startIndex
        let crlf = Data([0x0D, 0x0A])

        while index < raw.endIndex {
            guard let lineEnd = raw.range(of: crlf, options: [], in: index..<raw.endIndex),
                  let sizeStr = String(data: raw.subdata(in: index..<lineEnd.lowerBound), encoding: .ascii)?
                    .split(separator: ";").first?
                    .trimmingCharacters(in: .whitespaces),
                  let chunkSize = Int(sizeStr, radix: 16) else {
                break
            }
            if chunkSize == 0 { break }
            let dataStart = lineEnd.upperBound
            guard raw.distance(from: dataStart, to: raw.endIndex) >= chunkSize else { break }
            let dataEnd = raw.index(dataStart, offsetBy: chunkSize)
            result.append(raw.subdata(in: dataStart..<dataEnd))
            index = raw.index(dataEnd, offsetBy: min(2, raw.distance(from: dataEnd, to: raw.endIndex)))
        }
        return result
    }

    private nonisolated static func writeHTTPResponseAndClose(clientFD: Int32, response: RawHTTPResponse) {
        defer { Darwin.close(clientFD) }
        var head = "HTTP/1.1 \(response.statusCode) \(response.reasonPhrase)\r\n"
        for (k, v) in response.headers {
            head += "\(k): \(v)\r\n"
        }
        head += "Content-Length: \(response.body.count)\r\n"
        head += "Connection: close\r\n\r\n"

        var packet = Data(head.utf8)
        packet.append(response.body)
        _ = sendAll(clientFD, data: packet)
    }

    private nonisolated static func sendAll(_ fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var written = 0
            while written < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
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
}
