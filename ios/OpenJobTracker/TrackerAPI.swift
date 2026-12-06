import Foundation
import Security

struct Pairing: Codable {
    var origin: URL
    var key: String

    init(address: String, key: String) throws {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: value), let url = parts.url,
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              Self.secure(parts) else {
            throw TrackerError.message("Enter the private HTTPS address provided by your bridge.")
        }
        guard key.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
            throw TrackerError.message("Enter the 64-character bridge pairing key.")
        }
        origin = url
        self.key = key
    }

    private static func secure(_ url: URLComponents) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        if url.scheme == "http" && url.host == "127.0.0.1" { return true }
        #endif
        return url.scheme == "https"
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "OpenJobTracker.Mobile",
         kSecAttrAccount as String: "PrivateBridge"]
    }

    static func load() -> Pairing? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var data: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess, let data = data as? Data,
              let value = try? JSONDecoder().decode(Pairing.self, from: data) else { return nil }
        return try? Pairing(address: value.origin.absoluteString, key: value.key)
    }

    func save() throws {
        let data = try JSONEncoder().encode(self)
        let query = Self.query
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TrackerError.message("Could not store the pairing in Keychain.") }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TrackerError.message("Could not remove the pairing from Keychain.")
        }
    }
}

enum TrackerError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let value): value }
    }
}

struct Job: Codable, Identifiable {
    let id: String
    let title: String
    let company: String
    var status = "discovered"
    var jobUrl: URL?
    var jobDescription: String?
    var location: String?
    var country: String?
    var countryCodes: [String]?
    var indiaCities: [String]?
    var region: String?
    var workMode: String?
    var visaSupport: String?
    var visaEvidence: String?
    var discoverySource: String?
    var advertisedSalary: String?
    var fitSummary: String?
    var reason: String?
    var appliedAt: String?
    var confirmation: String?
    var review: Review?
    var applicationURL: URL?
    var sourceID: String?
    var queuedAt: Date?
    var postingExpiresAt: Date?
    var worldwideRemote: Bool?
    var browserApplication: Bool?
    var discoverySnippet: String?

    var place: String { location ?? country ?? "Location unspecified" }
    var postingIsOpen: Bool { postingExpiresAt.map { $0 > .now } ?? true }
}

struct Review: Codable {
    let requestId: String
    let method: String
    let mobileAccessible: Bool?
    let handoffUrl: URL?
    let preparedAt: String
    let expiresAt: String
    let instructions: String
    let uploadedFiles: [String]
    let summary: String

    var editableURL: URL? {
        guard mobileAccessible == true, method != "same_browser",
              let url = handoffUrl, url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }
    var expired: Bool { parseDate(expiresAt).map { $0 <= Date() } ?? true }
}

func parseDate(_ value: String) -> Date? {
    (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        ?? (try? Date(value, strategy: .iso8601))
}

struct TrackerState: Decodable {
    let version: Int
    let found: [Job]
    let pending: [Job]
    let submitted: [Job]
    let remaining: Int
    let active: Active?
    let run: Run
    let profile: Profile
    var discarded: [Job]?

    struct Run: Decodable { let status: String; let message: String }
    struct Active: Decodable { let id: String; let status: String; let purpose: String; let jobIds: [String] }
    struct Profile: Decodable { let resumeName: String?; let roles: [String]; let locations: [String]; let sources: [String] }

    func reviewing(_ job: Job) -> Bool {
        guard job.status == "ready_for_review", let review = job.review, review.requestId == active?.id else { return false }
        return run.status == "awaiting_review" || (run.status == "paused" && active?.status == "pausing")
    }
}

struct InterviewPlan: Codable {
    let description: String
    let questions: [Question]
    let gaps: [Gap]
    let plan: [Session]
    struct Question: Codable { let question: String; let sampleAnswer: String; let resumeEvidence: String }
    struct Gap: Codable { let requirement: String; let assessment: String; let practice: String }
    struct Session: Codable { let session: String; let duration: String; let tasks: [String]; let deliverable: String }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct TrackerAPI {
    let pairing: Pairing
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 165
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()

    struct Action: Encodable {
        var action: String? = nil
        var jobIds: [String]? = nil
        var id: String? = nil
        var confirmation: String? = nil
        var appliedAt: String? = nil
        var confirmedByUser: Bool? = nil
        var description: String? = nil
    }

    struct Acknowledgement: Decodable {}
    private struct ErrorResponse: Decodable { let error: String }

    func call<T: Decodable>(_ path: String, _ action: Action? = nil) async throws -> T {
        var request = URLRequest(url: pairing.origin.appending(path: path))
        request.setValue("Bearer " + pairing.key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let action {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(action)
        }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let error = try? JSONDecoder().decode(ErrorResponse.self, from: data)
            throw TrackerError.message(error?.error ?? "The private bridge could not complete the request.")
        }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw TrackerError.message("The bridge returned unexpected data. Update the app and tracker together.") }
    }

    func state() async throws -> TrackerState {
        let result: TrackerState = try await call("api/mobile")
        guard result.version == 1 else { throw TrackerError.message("This bridge and app use different versions.") }
        return result
    }
}
