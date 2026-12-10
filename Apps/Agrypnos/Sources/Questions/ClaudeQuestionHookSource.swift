import Foundation
import Darwin
#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

@MainActor
final class ClaudeQuestionHookSource {
    typealias Submit = @MainActor (QuestionAnswer) async -> QuestionDelivery
    typealias ReturnLocal = @MainActor () async -> Void
    typealias Receive = @MainActor (QuestionBatch, @escaping Submit, @escaping ReturnLocal) -> Bool
    private let socketURL: URL
    private let uptime: () -> TimeInterval
    private let receive: Receive
    /// The hook process went away while its question waited on the bot (Claude Code killed it).
    private let lost: @MainActor (QuestionKey) -> Void
    /// An AskUserQuestion the bot can't show (too long, too many options). It stays on the Mac.
    private let unforwardable: @MainActor () -> Void
    private var listener: DispatchSourceRead?
    private var bound = false
    init(socketURL: URL, uptime: @escaping () -> TimeInterval, receive: @escaping Receive,
         lost: @escaping @MainActor (QuestionKey) -> Void = { _ in },
         unforwardable: @escaping @MainActor () -> Void = {}) {
        self.socketURL = socketURL; self.uptime = uptime; self.receive = receive; self.lost = lost
        self.unforwardable = unforwardable
    }
    func start() throws {
        let fd: Int32
        do { fd = try LocalHookSocket.listen(url: socketURL) }
        catch { throw ClaudeAskUserQuestionPayload.Error.invalidRequest }
        bound = true
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.accept(fd) }
        source.setCancelHandler { close(fd) }
        listener = source
        source.resume()
    }
    private func accept(_ listenerFD: Int32) {
        let client = Darwin.accept(listenerFD, nil, nil)
        guard client >= 0 else { return }
        var uid = uid_t(), gid = gid_t()
        guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else { close(client); return }
        // Claude Code can kill the hook before the answer lands. A write to that closed socket
        // must fail, not end the app (the crash helper would drop the wake hold).
        var enabled: Int32 = 1
        _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        Task { @MainActor in await self.serve(client) }
    }
    private func serve(_ fd: Int32) async {
        defer { close(fd) }
        // Off the main actor: a stalled client must not freeze the safety checks that run there.
        guard let stdin = await Task.detached(operation: { LocalHookSocket.readRequest(fd) }).value else { return }
        guard let batch = try? ClaudeAskUserQuestionPayload.decode(stdin, receivedUptime: uptime()) else {
            if ClaudeAskUserQuestionPayload.isAskUserQuestion(stdin) { unforwardable() }
            _ = Darwin.write(fd, (ClaudeAskUserQuestionPayload.nativeFallback as NSData).bytes,
                ClaudeAskUserQuestionPayload.nativeFallback.count)
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            var resumed = false
            func finish(_ body: Data) {
                guard !resumed else { return }
                resumed = true
                _ = body.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, body.count) }
                cont.resume()
            }
            let submitted = receive(batch, { answer in
                let body = (try? ClaudeAskUserQuestionPayload.stdout(original: stdin, answer: answer))
                    ?? ClaudeAskUserQuestionPayload.nativeFallback
                finish(body)
                return .returnedToHook
            }, {
                finish(ClaudeAskUserQuestionPayload.nativeFallback)
            })
            if !submitted {
                finish(ClaudeAskUserQuestionPayload.nativeFallback)
                return
            }
            // Claude Code can end the hook with nobody at the Mac. Take its question off the bot.
            Task { @MainActor [lost] in
                while !resumed {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if !resumed, Self.peerClosed(fd) {
                        lost(batch.key)
                        finish(ClaudeAskUserQuestionPayload.nativeFallback)
                    }
                }
            }
        }
    }

    /// True once the hook has fully closed. The hook half-closes after its request, so `poll`
    /// reports a hang-up even while it waits; the kqueue write filter's EOF does not.
    nonisolated static func peerClosed(_ fd: Int32) -> Bool {
        let queue = kqueue()
        guard queue >= 0 else { return false }
        defer { close(queue) }
        var change = kevent(ident: UInt(fd), filter: Int16(EVFILT_WRITE), flags: UInt16(EV_ADD | EV_ENABLE),
                            fflags: 0, data: 0, udata: nil)
        var event = kevent()
        var now = timespec()
        return kevent(queue, &change, 1, &event, 1, &now) > 0 && event.flags & UInt16(EV_EOF) != 0
    }
    func stop() {
        listener?.cancel(); listener = nil
        if bound { unlink(socketURL.path); bound = false }
    }
}
