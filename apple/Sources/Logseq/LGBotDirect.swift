import Foundation

private final class BotDirectNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

@MainActor
final class LGBotDirect {
    private struct Offer: Decodable {
        let origin: String
        let botId: String
        let sessionId: String
        let runId: String
        let ticket: String
        let conversation: Bool?

        var botRoute: String { "/bots/" + botId }
        var destination: String { conversation == true ? botRoute : botRoute + "/sessions/" + sessionId }

        var url: URL? {
            guard var parts = URLComponents(string: origin), parts.scheme == "https",
                  let host = parts.host, host.range(
                    of: #"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){2}ts\.net$"#, options: .regularExpression
                  ) != nil, parts.user == nil, parts.password == nil, parts.path.isEmpty,
                  parts.query == nil, parts.fragment == nil else { return nil }
            parts.scheme = "wss"
            parts.path = "/logseq/runner"
            return parts.url
        }
    }

    private struct Envelope: Decodable { let direct: Offer? }

    private struct Preview: Decodable {
        let type: String
        let botId: String
        let sessionId: String
        let runId: String
    }

    private let session = URLSession(configuration: .ephemeral, delegate: BotDirectNoRedirect(), delegateQueue: nil)
    private var offer: Offer?
    private var socket: URLSessionWebSocketTask?
    private var reader: Task<Void, Never>?
    private var route = ""
    private var foreground = false
    private var lastAttempt: (runId: String, time: Date)?

    func setForeground(_ active: Bool) {
        foreground = active
        if !active {
            close()
            lastAttempt = nil
        }
    }

    func updateRoute(_ next: String) -> Bool {
        guard next != route else { return false }
        let keep = offer?.destination == next
        route = next
        if !keep { close() }
        lastAttempt = nil
        return next.hasPrefix("/bots/")
    }

    func connect(_ body: String, deliver: @escaping @MainActor (String) async -> Void) {
        guard foreground, body.contains("\"direct\""),
              let next = (try? JSONDecoder().decode(Envelope.self, from: Data(body.utf8)))?.direct,
              next.botRoute == route || next.destination == route,
              offer?.runId != next.runId, let url = next.url,
              (1...600).contains(next.ticket.count) else { return }
        if let lastAttempt, lastAttempt.runId == next.runId, Date().timeIntervalSince(lastAttempt.time) < 10 {
            return
        }
        close()
        lastAttempt = (next.runId, Date())

        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Bearer " + next.ticket, forHTTPHeaderField: "Authorization")
        let connection = session.webSocketTask(with: request)
        connection.maximumMessageSize = 64 * 1024
        socket = connection
        offer = next
        connection.resume()
        reader = Task { [weak self] in
            defer {
                if self?.socket === connection { self?.close() }
            }
            while !Task.isCancelled, let frame = try? await connection.receive() {
                guard let self, self.socket === connection else { return }
                guard case .string(let text) = frame,
                      let event = try? JSONDecoder().decode(Preview.self, from: Data(text.utf8)),
                      event.type == "bots.preview", event.runId == next.runId,
                      event.botId == next.botId, event.sessionId == next.sessionId else { continue }
                await deliver(text)
            }
        }
    }

    func close() {
        reader?.cancel()
        reader = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        offer = nil
    }
}
