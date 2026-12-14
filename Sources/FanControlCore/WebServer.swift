import Foundation
import Network

/// Minimal HTTP/1.1 server (one request per connection) for the dashboard.
///
/// Protections, since it listens on localhost and can change fan rules:
/// - When bound to loopback, the Host header must be a loopback name (defeats DNS rebinding).
/// - Writes (POST) need `Content-Type: application/json` and an `X-FanControl-Request` header.
///   Browsers cannot send those cross-origin without a CORS preflight, which we never grant (no CSRF).
public final class WebServer {
    public struct Request {
        public let method: String
        public let path: String
        public let query: [String: String]
        public let headers: [String: String]   // lower-cased names
        public let body: Data
    }

    public struct Response {
        public var status: Int = 200
        public var contentType: String = "application/json"
        public var body: Data
        public init(status: Int = 200, contentType: String = "application/json", body: Data) {
            self.status = status; self.contentType = contentType; self.body = body
        }
        public static func json<T: Encodable>(_ v: T, status: Int = 200) -> Response {
            let enc = JSONEncoder()
            enc.outputFormatting = [.withoutEscapingSlashes]
            return Response(status: status, body: (try? enc.encode(v)) ?? Data("{}".utf8))
        }
        public static func text(_ s: String, status: Int) -> Response {
            Response(status: status, contentType: "text/plain; charset=utf-8", body: Data(s.utf8))
        }
    }

    public typealias Handler = (Request) -> Response

    private let listener: NWListener
    private let handler: Handler
    private let loopbackOnly: Bool
    private let port: UInt16
    private let queue = DispatchQueue(label: "fancontrol.web")
    private static let maxBody = 1 << 20

    public init(host: String, port: UInt16, handler: @escaping Handler) throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let p = NWEndpoint.Port(rawValue: port) else { throw NWError.posix(.EINVAL) }
        if host == "0.0.0.0" || host == "*" {
            listener = try NWListener(using: params, on: p)
            loopbackOnly = false
        } else {
            params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: p)
            listener = try NWListener(using: params)
            loopbackOnly = ["127.0.0.1", "localhost", "::1"].contains(host)
        }
        self.port = port
        self.handler = handler
    }

    public func start(onState: @escaping (String) -> Void) {
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: onState("listening")
            case .failed(let e): onState("failed: \(e)")
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] c in self?.serve(c) }
        listener.start(queue: queue)
    }

    public func stop() { listener.cancel() }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<end.lowerBound], as: UTF8.self)
                let headers = Self.parseHeaders(head)
                let length = Int(headers["content-length"] ?? "") ?? 0
                let body = buf[end.upperBound...]
                if length > Self.maxBody {
                    self.send(c, .text("payload too large", status: 413))
                } else if body.count >= length {
                    self.respond(c, head: head, headers: headers, body: Data(body.prefix(length)))
                } else if err != nil || done {
                    c.cancel()
                } else {
                    self.receive(c, buffer: buf)
                }
            } else if err != nil || done || buf.count > 65536 {
                c.cancel()
            } else {
                self.receive(c, buffer: buf)
            }
        }
    }

    static func parseHeaders(_ head: String) -> [String: String] {
        var h: [String: String] = [:]
        for line in head.split(separator: "\r\n").dropFirst() {
            guard let i = line.firstIndex(of: ":") else { continue }
            h[line[..<i].trimmingCharacters(in: .whitespaces).lowercased()] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        return h
    }

    private func hostAllowed(_ headers: [String: String]) -> Bool {
        guard loopbackOnly else { return true }
        guard let host = headers["host"] else { return false }
        return ["127.0.0.1", "localhost", "[::1]"].flatMap { [$0, "\($0):\(port)"] }.contains(host.lowercased())
    }

    private func respond(_ c: NWConnection, head: String, headers: [String: String], body: Data) {
        let parts = head.split(separator: "\r\n").first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return send(c, .text("bad request", status: 400)) }
        let method = String(parts[0])
        guard hostAllowed(headers) else { return send(c, .text("forbidden host", status: 403)) }
        if method == "POST" {
            guard headers["x-fancontrol-request"] != nil,
                  headers["content-type"]?.lowercased().hasPrefix("application/json") == true
            else { return send(c, .text("forbidden", status: 403)) }
        } else if method != "GET" {
            return send(c, .text("method not allowed", status: 405))
        }
        let comps = URLComponents(string: String(parts[1]))
        var q: [String: String] = [:]
        for item in comps?.queryItems ?? [] { q[item.name] = item.value ?? "" }
        send(c, handler(Request(method: method, path: comps?.path ?? "/", query: q, headers: headers, body: body)))
    }

    private func send(_ c: NWConnection, _ res: Response) {
        let reasons = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed",
                       413: "Payload Too Large", 422: "Unprocessable Entity", 500: "Internal Server Error"]
        var out = Data("HTTP/1.1 \(res.status) \(reasons[res.status] ?? "Error")\r\nContent-Type: \(res.contentType)\r\nContent-Length: \(res.body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n".utf8)
        out.append(res.body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}
