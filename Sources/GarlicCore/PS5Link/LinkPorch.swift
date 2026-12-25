import Foundation

/// How a PS5 finds this device: through its search, or because this device speaks up.
///
/// A PS5 calls out to the whole network when it looks for another one. Wi-Fi often loses
/// such calls, and then nobody shows up on the PS5 for a while. So this device also
/// answers without being asked, and only ever to the one PS5 it works with.
public final class LinkPorch: @unchecked Sendable {
    /// The PS5 heard of this device, or it chose it on its screen.
    public enum News: Sendable, Equatable { case seen, chosen }

    let console: LinkConsole
    let route: LinkRoute
    let ports: LinkPorts
    private let name: String
    private let wantsData: Bool

    /// Whoever uses the porch stops everything on it with this.
    let stop = LinkStop()
    private let lock = NSLock()
    private var box: LinkSocket?
    private var doors: (command: LinkSocket, data: LinkSocket?)?
    private var serving: [Task<Void, Never>] = []

    // What is known so far.
    private var opened: TimeInterval = 0
    private var listening: (port: UInt16, since: TimeInterval)?
    private var talking = 0, questions = 0, rounds = 0
    private var eager = false
    private var restsUntil: TimeInterval = 0
    private var told: [News] = []
    private var listener: (@Sendable (News, String) -> Void)?
    private var detail: (@Sendable (String) -> Void)?

    /// How long the PS5's own search gets before this device speaks up.
    var quiet: TimeInterval = 3
    var beat: TimeInterval = 1
    /// How long a call tells where the PS5 listens. After that it may have gone back and begun anew.
    var fresh: TimeInterval = 15
    /// The ports a system hands out by itself. The PS5 searches from one of them.
    var guesses: ClosedRange<UInt16> = 49152...65535

    /// - Parameter data: also opens the door the saves go through.
    public init(console: LinkConsole, route: LinkRoute, name: String, ports: LinkPorts = LinkPorts(), data: Bool = true) {
        self.console = console
        self.route = route
        self.name = name
        self.ports = ports
        wantsData = data
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    // MARK: Opening and closing

    /// Opens the doors. A PS5 that comes too early waits in front of them.
    public func open() throws {
        guard locked({ self.box == nil }) else { return }
        try stop.check()
        let box = try LinkSocket.mailbox(on: 0, port: ports.search, stop: stop)
        do {
            let command = try LinkSocket.listener(on: .v4(route.local), port: ports.command, stop: stop)
            do {
                let data = wantsData ? try LinkSocket.listener(on: .v4(route.local), port: ports.data, stop: stop) : nil
                locked {
                    self.box = box
                    doors = (command, data)
                    opened = LinkWait.now
                }
            } catch {
                command.close()
                throw error
            }
        } catch {
            box.close()
            throw error
        }
        let tasks: [Task<Void, Never>] = [Task { [self] in _ = try? await answer(box) }, Task { [self] in _ = try? await speakUp(box) }]
        locked { serving = tasks }
    }

    /// Closes everything. When this returns, the ports are free again.
    public func shut() async {
        stop.stop()
        let tasks = locked { serving }
        tasks.forEach { $0.cancel() }
        // Nobody may read from a door while it is closed. This takes a moment at most.
        for task in tasks { await task.value }
        locked {
            doors?.command.close()
            doors?.data?.close()
            box?.close()
        }
    }

    /// Lets everything on it stop, for places that cannot wait.
    public func close() { Task { await shut() } }

    var commandDoor: LinkSocket? { locked { doors?.command } }
    var dataDoor: LinkSocket? { locked { doors?.data } }

    // MARK: What is known

    /// Seconds since the doors were opened.
    var age: TimeInterval { locked { LinkWait.now - opened } }

    /// Hears of everything from now on, and once more of what happened before.
    /// - Parameter detail: for the log.
    public func attend(_ listener: (@Sendable (News, String) -> Void)?, detail: (@Sendable (String) -> Void)? = nil) {
        let before = locked { () -> [News] in
            self.listener = listener
            self.detail = detail
            return told
        }
        for news in before { listener?(news, "before") }
    }

    /// The saves are ready, so somebody stands in front of the PS5 now. Until then there is no hurry.
    func hurry() {
        locked {
            eager = true
            rounds = 0
        }
    }

    /// As long as the PS5 is connected, it does not look for anybody.
    func talk(_ on: Bool) { locked { talking += on ? 1 : -1 } }

    /// The PS5 has what it needs and gets ready, so for a while it does not look for anybody.
    /// If it does after all, that ends the rest.
    func rest(_ seconds: TimeInterval) {
        locked {
            restsUntil = LinkWait.now + seconds
            listening = nil
        }
    }

    private func heard(_ question: String, port: UInt16) {
        let news: News = question == "SRCH" ? .seen : .chosen
        let (first, count, age, listener, detail) = locked { () -> (Bool, Int, TimeInterval, (@Sendable (News, String) -> Void)?, (@Sendable (String) -> Void)?) in
            questions += 1
            if news == .seen {
                listening = (port, LinkWait.now)
                restsUntil = 0
            }
            let first = !told.contains(news)
            if first { told.append(news) }
            return (first, questions, LinkWait.now - opened, self.listener, self.detail)
        }
        let when = String(format: "%.1f", age)
        // Enough to see how often a PS5 looks around, without filling the log.
        if count <= 12 { detail?("Your PS5 asked after \(when) s: \(question) from port \(port).") }
        if first { listener?(news, when) }
    }

    // MARK: Answering

    private func answer(_ box: LinkSocket) async throws {
        while true {
            try await stop.run { [self] in
                guard let question = try box.message(LinkWait(1)), question.from == console.address,
                      let answer = LinkAnswer.answer(to: question.text, name: name, firmware: console.firmware, local: route.local, commandPort: ports.command) else { return }
                box.post(answer, to: .v4(question.from), port: question.port)
                heard(String(question.text.prefix { $0 != " " }), port: question.port)
            }
            try Task.checkCancellation()
        }
    }

    // MARK: Speaking up

    private enum Beat { case rest, call(UInt16), guess }

    private func next(_ beats: Int) -> Beat {
        locked {
            guard talking == 0, LinkWait.now >= restsUntil else { return .rest }
            // One tiny message a second, for as long as the PS5 was looking a moment ago.
            if let listening, LinkWait.now - listening.since < fresh { return .call(listening.port) }
            guard LinkWait.now - opened >= quiet else { return .rest }
            // Guessing the port takes about 3 MB, so it happens now and then, and not for ever.
            let every = eager ? (rounds < 60 ? 2 : 5) : 6
            guard beats % every == 0, eager || rounds < 100 else { return .rest }
            rounds += 1
            return .guess
        }
    }

    private func speakUp(_ box: LinkSocket) async throws {
        guard let message = LinkAnswer.answer(to: "SRCH *", name: name, firmware: console.firmware, local: route.local, commandPort: ports.command) else { return }
        var beats = 0, said = false
        while true {
            try await Task.sleep(nanoseconds: UInt64(beat * 1_000_000_000))
            beats += 1
            switch next(beats) {
            case .rest: continue
            case .call(let port): box.post(message, to: .v4(console.address), port: port)
            case .guess:
                if !said {
                    said = true
                    let (age, detail) = locked { (LinkWait.now - opened, self.detail) }
                    detail?(String(format: "No call from your PS5 after %.1f s, so this iPad speaks up by itself.", age))
                }
                try await stop.run { [self] in try guess(box, message) }
            }
        }
    }

    private func guess(_ box: LinkSocket, _ message: Data) throws {
        for port in guesses {
            // Not all at once, or the Wi-Fi drops most of them.
            if port % 64 == 0 {
                try stop.check()
                if locked({ listening.map { LinkWait.now - $0.since < fresh } ?? false || talking > 0 }) { return }
                usleep(2_000)
            }
            if !box.post(message, to: .v4(console.address), port: port) {
                usleep(4_000)
                box.post(message, to: .v4(console.address), port: port)
            }
        }
    }
}
