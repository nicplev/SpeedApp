import Foundation
import Security
import SwiftUI

struct CoachConnection: Codable {
    static let firebaseOrigin = "https://australia-southeast2-speedapp-pilot-au.cloudfunctions.net"
    static let firebaseProfile = firebaseOrigin + "/speedAppProfile/v1/profile"
    var isFirebasePilot: Bool { endpoint.absoluteString == Self.firebaseProfile }

    let endpoint: URL
    let token: String

    init(address: String, token: String) throws {
        guard let c = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme?.lowercased() == "https", c.host?.isEmpty == false, c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil, let base = c.url,
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CoachServiceError.configuration }
        if [Self.firebaseOrigin + "/speedAppProfile", Self.firebaseProfile].contains(base.absoluteString),
           let service = URL(string: Self.firebaseProfile) {
            endpoint = service
        } else {
            guard ["","/","/v1/profile"].contains(c.path) else { throw CoachServiceError.configuration }
            endpoint = c.path == "/v1/profile" ? base : base.appendingPathComponent("v1/profile")
        }
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let query: [String: Any] = [kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"SpeedApp.CoachPilot.v1", kSecAttrAccount as String:"pilot"]
    static func read() -> CoachConnection? {
        var q = query
        q[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &data) == errSecSuccess, let bytes = data as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: bytes)
    }
    func save() throws {
        let attributes: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let updated = SecItemUpdate(Self.query as CFDictionary, attributes as CFDictionary)
        if updated == errSecItemNotFound {
            let add = Self.query.merging(attributes) { _, new in new }
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw CoachServiceError.keychain }
        } else if updated != errSecSuccess { throw CoachServiceError.keychain }
    }
    static func remove() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw CoachServiceError.keychain }
    }
}

enum CoachServiceError: LocalizedError {
    case configuration, keychain, denied, limit, unavailable, saveFailed
    var errorDescription: String? {
        switch self {
        case .saveFailed: return "The pilot could not save this summary. Your local records are available. You can retry the upload."
        case .configuration: return "Enter the pilot’s HTTPS address and your coach access token."
        case .keychain: return "The device could not update the pilot connection."
        case .denied: return "The pilot declined this coach token. Check the connection in Settings."
        case .limit: return "The pilot’s request limit has been reached. The local profile is still available."
        case .unavailable: return "An evidence-backed draft is unavailable. You can retry or use the local profile."
        }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

enum CoachService {
    static func draft(for evidence: ProfileEvidence, connection: CoachConnection,
                      athleteID: String? = nil, runID: UUID? = nil,
                      config: URLSessionConfiguration = .ephemeral) async throws -> CoachDraft {
        var headers: [String:String] = [:]
        if connection.isFirebasePilot, let athleteID, let runID {
            headers = ["X-SpeedApp-Athlete":athleteID, "X-SpeedApp-Run":runID.uuidString]
        }
        let data = try await post(evidence, to: connection.endpoint, token: connection.token, headers: headers, config: config)
        guard data.count < 8192, let draft = try? JSONDecoder().decode(CoachDraft.self, from: data),
              draft.valid(for: evidence) else { throw CoachServiceError.unavailable }
        return draft
    }

    static func save(_ summary: PilotSummary, connection: CoachConnection,
                     config: URLSessionConfiguration = .ephemeral) async throws {
        guard connection.isFirebasePilot, let url = URL(string: CoachConnection.firebaseOrigin + "/speedAppData/v1/summaries") else {
            throw CoachServiceError.configuration
        }
        let data = try await post(summary, to: url, token: connection.token, headers: [:], config: config, saving: true)
        guard let receipt = try? JSONDecoder().decode([String:Bool].self,from:data), receipt["saved"] == true else {
            throw CoachServiceError.saveFailed
        }
    }

    private static func post<T: Encodable>(_ body: T, to url: URL, token: String, headers: [String:String],
                                           config: URLSessionConfiguration, saving: Bool = false) async throws -> Data {
        config.timeoutIntervalForRequest = 35
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        for (name,value) in headers { request.setValue(value, forHTTPHeaderField:name) }
        request.httpBody = try JSONEncoder().encode(body)
        let (data,response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401,403: throw CoachServiceError.denied
        case 429: throw CoachServiceError.limit
        default: throw saving ? CoachServiceError.saveFailed : CoachServiceError.unavailable
        }
    }
}

struct CoachConnectionSettings: View {
    @State private var address = CoachConnection.firebaseProfile
    @State private var token = ""
    @State private var message: String?
    var body: some View {
        Form {
            Section {
                TextField("HTTPS pilot address", text: $address).keyboardType(.URL)
                SecureField("Coach access token", text: $token)
                Button("Save connection") {
                    do { try CoachConnection(address: address, token: token).save(); message = "Connection saved on this device." }
                    catch { message = error.localizedDescription }
                }
                Button("Disconnect", role: .destructive) {
                    do { try CoachConnection.remove(); address = ""; token = ""; message = "Disconnected." }
                    catch { message = error.localizedDescription }
                }
            } footer: { Text("Use the address and individual coach token from your pilot administrator. Save summaries or generate a draft from an athlete’s profile.") }
            if let message { Text(message) }
        }.textInputAutocapitalization(.never).autocorrectionDisabled()
        .navigationTitle("Pilot connection").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let saved = CoachConnection.read() { address = saved.endpoint.absoluteString; token = saved.token }
        }
    }
}
