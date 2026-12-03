import Foundation
import Security
import SwiftUI

struct CoachConnection: Codable {
    let endpoint: URL
    let token: String

    init(address: String, token: String) throws {
        guard let c = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme?.lowercased() == "https", c.host?.isEmpty == false, c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil, ["","/","/v1/profile"].contains(c.path), let base = c.url,
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CoachServiceError.configuration }
        endpoint = c.path == "/v1/profile" ? base : base.appendingPathComponent("v1/profile")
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

private enum CoachServiceError: LocalizedError {
    case configuration, keychain, denied, limit, unavailable
    var errorDescription: String? {
        switch self {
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
                      config: URLSessionConfiguration = .ephemeral) async throws -> CoachDraft {
        config.timeoutIntervalForRequest = 35
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: connection.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + connection.token, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(evidence)
        let (data,response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200:
            guard data.count < 8192, let draft = try? JSONDecoder().decode(CoachDraft.self, from: data),
                  draft.valid(for: evidence) else { throw CoachServiceError.unavailable }
            return draft
        case 401,403: throw CoachServiceError.denied
        case 429: throw CoachServiceError.limit
        default: throw CoachServiceError.unavailable
        }
    }
}

struct CoachConnectionSettings: View {
    @State private var address = ""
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
            } footer: { Text("Use the address and individual coach token from your pilot administrator. Generate a draft from an athlete’s profile.") }
            if let message { Text(message) }
        }.textInputAutocapitalization(.never).autocorrectionDisabled()
        .navigationTitle("AI pilot connection").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let saved = CoachConnection.read() { address = saved.endpoint.absoluteString; token = saved.token }
        }
    }
}
