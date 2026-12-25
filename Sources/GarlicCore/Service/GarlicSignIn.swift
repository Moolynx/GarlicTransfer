import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The key that lets this device use somebody's GarlicSaves account.
public struct SignIn: Codable, Equatable, Sendable {
    public let key: String
    public let installation: String
    public let name: String?

    public init(key: String, installation: String, name: String?) {
        self.key = key
        self.installation = installation
        self.name = name
    }
}

/// A code the person types on the GarlicSaves page to let this app in.
public struct SignInCode: Sendable, Equatable {
    public let code: String
    public let page: URL
    let device: String
    let every: TimeInterval
    public let ends: Date
}

public struct GarlicAccount: Decodable, Sendable, Equatable {
    public let name: String
    public let isSupporter: Bool
    public let supporterUntil: Date?
    public let plan: String?
    public let renews: Bool
    public let nextRenewal: Date?

    private enum Key: String, CodingKey { case username, supporter, supporter_until, subscription_type, auto_renew, next_renewal }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        func date(_ key: Key) throws -> Date? { try values.decodeIfPresent(String.self, forKey: key).flatMap(Self.date) }
        name = try values.decode(String.self, forKey: .username)
        isSupporter = try values.decodeIfPresent(Bool.self, forKey: .supporter) ?? false
        supporterUntil = try date(.supporter_until)
        plan = try values.decodeIfPresent(String.self, forKey: .subscription_type)
        renews = try values.decodeIfPresent(Bool.self, forKey: .auto_renew) ?? false
        nextRenewal = try date(.next_renewal)
    }

    public init(name: String, isSupporter: Bool, supporterUntil: Date? = nil) {
        self.name = name
        self.isSupporter = isSupporter
        self.supporterUntil = supporterUntil
        plan = nil
        renews = false
        nextRenewal = nil
    }

    static func date(_ text: String) -> Date? {
        let reader = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [.withInternetDateTime, [.withInternetDateTime, .withFractionalSeconds]] {
            reader.formatOptions = options
            if let date = reader.date(from: text) { return date }
        }
        return nil
    }

    /// Whether its saves go into the Priority Queue. Without an end date it lasts for ever.
    public func hasPriority(at now: Date = Date()) -> Bool { isSupporter && (supporterUntil.map { $0 > now } ?? true) }
}

extension GarlicSaves {
    /// Asks for a code. GarlicSaves only gives out a few of them each hour.
    public func signInCode() async throws -> SignInCode {
        let tooMany = GarlicError.told("GarlicSaves gave out too many codes. Try again in an hour.")
        guard await rests.left(.codes) == nil else { throw tooMany }
        let asked = Date(), answer = try await ask(request("api/v1/device/code", json: ["name": "GarlicTransfer for iPad"]), patience: 20)
        if answer.status == 429 {
            await rests.rest(.codes, for: answer.rest ?? 3600)
            throw tooMany
        }
        struct Reply: Decodable {
            let device_code: String
            let user_code: String
            let verification_uri: URL
            let expires_in: Double?
            let interval: Double?
        }
        let reply = try read(Reply.self, from: answer)
        // The page opens in Safari, so it has to be GarlicSaves and nothing else.
        guard reply.verification_uri.scheme == address.scheme, reply.verification_uri.host == address.host, reply.verification_uri.port == address.port, reply.verification_uri.user == nil,
              !reply.user_code.isEmpty, !reply.device_code.isEmpty else { throw GarlicError.told("GarlicSaves sent a sign-in page this app does not trust.") }
        return SignInCode(code: reply.user_code, page: reply.verification_uri, device: reply.device_code, every: max(3, reply.interval ?? 3), ends: asked.addingTimeInterval(min(600, reply.expires_in ?? 600)))
    }

    /// Returns once the person typed the code on the page.
    public func signIn(with code: SignInCode) async throws -> SignIn {
        let over = GarlicError.told("This code is no longer valid. Ask for a new one."), request = try request("api/v1/device/token", json: ["device_code": code.device])
        var wait = code.every
        while Date().addingTimeInterval(wait) < code.ends {
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            let answer: Answer
            do { answer = try await ask(request, patience: 15) } catch {
                // The person is on the website now, and iPadOS may cut the connection of an app
                // that is not in front. As long as the code counts, it is worth asking again.
                try Task.checkCancellation()
                wait = code.every
                continue
            }
            switch answer.status {
            case 200 where (try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any])?["worker_key"] == nil && String(decoding: answer.body, as: UTF8.self).contains("pending"):
                wait = code.every
            case 200:
                struct Reply: Decodable {
                    let worker_key: String
                    let installation_id: String
                    let username: String?
                }
                let reply = try read(Reply.self, from: answer)
                // Both go into the header of every request from now on.
                guard [reply.worker_key, reply.installation_id].allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (33...126).contains($0) } }) else {
                    throw GarlicError.told("GarlicSaves sent an answer this app does not understand.")
                }
                return SignIn(key: reply.worker_key, installation: reply.installation_id, name: reply.username)
            case 202: wait = code.every
            case 429, 500...599: wait = max(code.every, min(60, answer.rest ?? 10))
            case 403: throw GarlicError.told("GarlicSaves did not let this app in. Ask for a new code to try again.")
            case 404, 410: throw over
            default: try accept(answer)
            }
        }
        throw over
    }

    /// Who is signed in, and whether they have Priority.
    public func account() async throws -> GarlicAccount { try read(GarlicAccount.self, from: await ask(request("api/v1/account"), patience: 12)) }

    /// The server does not accept this sign-in any more.
    public static func isSignedOut(_ error: Error) -> Bool {
        if case .answered(let status, _)? = error as? GarlicError { return status == 401 || status == 403 }
        return false
    }

    /// Something that may work a moment later.
    static func isPassing(_ error: Error) -> Bool {
        guard let error = error as? URLError else {
            // An app that was asleep finds its connections cut. Sometimes the system says so in its own words.
            let system = error as NSError
            if system.domain == NSPOSIXErrorDomain { return [ECONNABORTED, ECONNRESET, ENOTCONN, ETIMEDOUT, EPIPE, ENETDOWN, ENETUNREACH, EHOSTUNREACH].contains(Int32(system.code)) }
            return error as? GarlicError == .tooLate
        }
        return [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff].contains(error.code)
    }

    static func isPassing(_ status: Int) -> Bool { [408, 429, 500, 502, 503, 504].contains(status) || (520...524).contains(status) }
}
