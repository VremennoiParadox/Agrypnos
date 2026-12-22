import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

struct TelegramInboundPollSnapshot: Equatable, Sendable {
    var enabled: Bool
    var token: String?
    var chatId: String?
    var cursor: TelegramInboundCursor
}

enum TelegramInboundHTTP {
    static let requestTimeout: TimeInterval = 35

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = requestTimeout + 5
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// Do not log `request.url` — the bot token is in the path.
    static func fetch(_ request: NotifOutboundRequest) async -> Data? {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.httpMethod
        if !request.body.isEmpty {
            urlRequest.httpBody = request.body
        }
        urlRequest.timeoutInterval = requestTimeout
        for (header, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: header)
        }
        do {
            let (data, response) = try await session.data(for: urlRequest)
            let status = (response as? HTTPURLResponse)?.statusCode
            guard let status, (200...299).contains(status) else { return nil }
            return data
        } catch {
            return nil
        }
    }

    static func exchangeQuestion(_ request: NotifOutboundRequest, timeout: TimeInterval = 10) async -> QuestionHTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.httpMethod
        urlRequest.httpBody = request.body
        urlRequest.timeoutInterval = timeout
        for (header, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: header) }
        do {
            let (data, response) = try await session.data(for: urlRequest)
            return QuestionHTTPResponse(statusCode: (response as? HTTPURLResponse)?.statusCode, body: data)
        } catch {
            return QuestionHTTPResponse(statusCode: nil, body: Data())
        }
    }

    static func send(_ request: NotifOutboundRequest) async {
        _ = await fetch(request)
    }
}

/// Long-poll `getUpdates` on the user's bot. Never log the request URL — the token is in the path.
@MainActor
final class TelegramInboundPoller {
    static let retryNanos: UInt64 = 5_000_000_000

    weak var runtime: WatchRuntime?
    private var task: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var heldForSleep = false
    private var promoteNextAck = false
    /// The failure already shown for this streak, so a lasting one is said once.
    private var shownFailure: TelegramPollFailure?

    func sync() {
        if shouldPoll() {
            startLoop(session: .leftover)
        } else {
            invalidate()
        }
    }

    func restartForWakeMiss() {
        heldForSleep = false
        invalidate()
        guard shouldPoll() else { return }
        runtime?.beginTelegramInboundWakeMissSession()
        armPostWakePromotion()
        startLoop(session: .keepCursor)
    }

    func stop() {
        invalidate()
    }

    /// Stops `getUpdates` before sleep. `restartForWakeMiss` is what starts it again.
    func stopForSleep() {
        heldForSleep = true
        invalidate()
    }

    func invalidate() {
        generation &+= 1
        task?.cancel()
        task = nil
        promoteNextAck = false
    }

    /// How long to wait before the next poll, or nil to stop until settings change.
    private func note(_ failure: TelegramPollFailure, generation captured: UInt64) -> UInt64? {
        guard accepts(generation: captured) else { return nil }
        defer { shownFailure = failure }
        switch failure {
        case .paused(let text):
            if shownFailure != failure { runtime?.notify(text) }
            task?.cancel()
            task = nil
            return nil
        case .conflict(let text):
            if shownFailure != failure { runtime?.notify(text) }
            return Self.retryNanos
        case .rateLimited(let seconds):
            return UInt64(seconds) * 1_000_000_000
        case .transient:
            return Self.retryNanos
        }
    }

    func accepts(generation captured: UInt64) -> Bool {
        TelegramInboundGeneration.allowsApply(current: generation, captured: captured)
    }

    func armPostWakePromotion() {
        promoteNextAck = true
    }

    func takePostWakePromotion() -> Bool {
        guard promoteNextAck else { return false }
        promoteNextAck = false
        return true
    }

    private func shouldPoll() -> Bool {
        guard let runtime else { return false }
        let snap = runtime.telegramInboundPollSnapshot()
        return TelegramInboundPolicy.shouldPoll(
            enabled: snap.enabled,
            botToken: snap.token,
            chatId: snap.chatId
        )
    }

    private enum SessionStart {
        case leftover
        case keepCursor
    }

    private func startLoop(session: SessionStart) {
        guard !heldForSleep else { return }
        guard task == nil else { return }
        switch session {
        case .leftover:
            // Started from settings, not a wake: a new token that is rejected too must say so again.
            shownFailure = nil
            runtime?.beginTelegramInboundPollSession()
        case .keepCursor:
            break
        }
        runtime?.registerTelegramBotCommands()
        let capturedGeneration = generation
        task = Task.detached { [weak self] in
            while !Task.isCancelled {
                let snap = await MainActor.run { self?.runtime?.telegramInboundPollSnapshot() }
                guard let snap else { return }
                guard
                    TelegramInboundPolicy.shouldPoll(
                        enabled: snap.enabled,
                        botToken: snap.token,
                        chatId: snap.chatId
                    ),
                    let token = snap.token,
                    let request = NotifOutboundRequestFactory.telegramGetUpdates(
                        botToken: token,
                        offset: snap.cursor.offset,
                        timeout: snap.cursor.pollTimeout
                    )
                else {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                let response = await TelegramInboundHTTP.exchangeQuestion(request, timeout: TelegramInboundHTTP.requestTimeout)
                if Task.isCancelled { return }
                guard let status = response.statusCode, (200...299).contains(status),
                      TelegramGetUpdatesParser.accepted(response.body) else {
                    let failure = TelegramPollFailure.classify(status: response.statusCode, body: response.body)
                    guard let wait = await MainActor.run(body: { self?.note(failure, generation: capturedGeneration) })
                    else { return }
                    try? await Task.sleep(nanoseconds: wait)
                    continue
                }
                await MainActor.run { self?.shownFailure = nil }
                let updates = TelegramGetUpdatesParser.parse(response.body)
                await MainActor.run {
                    self?.runtime?.finishTelegramInboundPoll(
                        generation: capturedGeneration,
                        fetchedToken: token,
                        cursor: snap.cursor,
                        updates: updates
                    )
                }
            }
        }
    }
}
