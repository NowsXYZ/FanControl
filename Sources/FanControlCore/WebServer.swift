import Foundation
import Network

/// Minimal HTTP/1.1 server (GET only, one request per connection) for the dashboard.
public final class WebServer {
    public struct Response {
        public var status: Int = 200
        public var contentType: String = "application/json"
        public var body: Data
        public init(status: Int = 200, contentType: String = "application/json", body: Data) {
            self.status = status; self.contentType = contentType; self.body = body
        }
    }

    public typealias Handler = (_ path: String, _ query: [String: String]) -> Response

    private let listener: NWListener
    private let handler: Handler
    private let queue = DispatchQueue(label: "fancontrol.web")

    public init(host: String, port: UInt16, handler: @escaping Handler) throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let p = NWEndpoint.Port(rawValue: port) else { throw NWError.posix(.EINVAL) }
        if host == "0.0.0.0" || host == "*" {
            listener = try NWListener(using: params, on: p)
        } else {
            params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: p)
            listener = try NWListener(using: params)
        }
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
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, err in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(c, head: String(decoding: buf[..<end.lowerBound], as: UTF8.self))
            } else if err != nil || done || buf.count > 65536 {
                c.cancel()
            } else {
                self.receive(c, buffer: buf)
            }
        }
    }

    private func respond(_ c: NWConnection, head: String) {
        let parts = head.split(separator: "\r\n").first?.split(separator: " ") ?? []
        var res: Response
        if parts.count >= 2, parts[0] == "GET" {
            let comps = URLComponents(string: String(parts[1]))
            var q: [String: String] = [:]
            for item in comps?.queryItems ?? [] { q[item.name] = item.value ?? "" }
            res = handler(comps?.path ?? "/", q)
        } else {
            res = Response(status: 405, contentType: "text/plain", body: Data("method not allowed".utf8))
        }
        let reason = [200: "OK", 404: "Not Found", 405: "Method Not Allowed"][res.status] ?? "Error"
        var out = Data("HTTP/1.1 \(res.status) \(reason)\r\nContent-Type: \(res.contentType)\r\nContent-Length: \(res.body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
        out.append(res.body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}
