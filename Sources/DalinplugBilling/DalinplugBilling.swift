import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Raised for any non-2xx response or a failed webhook check.
public struct BillingError: Error, CustomStringConvertible {
    public let message: String
    public let status: Int
    public var description: String { message }
}

/// The answer to "may this customer use this feature right now".
public struct Check: Decodable, Equatable {
    public let featureKey: String
    public let allowed: Bool
    public let limitValue: Int64?
    public let consumed: Int64
    public let remaining: Int64?
}

public struct CheckoutSession: Decodable {
    public let subscriptionId: String
    public let customerId: String
    public let invoiceId: String?
    /// Send the buyer here to pay. Nil when the plan starts with a trial.
    public let payUrl: String?
    public let status: String
}

public struct CustomerToken: Decodable {
    public let token: String
    public let expiresAt: String
}

private func send<T: Decodable>(_ type: T.Type, session: URLSession, method: String, url: URL, headers: [String: String], body: [String: Any]? = nil) async throws -> T {
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.timeoutInterval = 30
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("dalinplug-billing-swift/0.1.0", forHTTPHeaderField: "User-Agent")
    for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, response) = try await session.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
        let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let detail = (parsed?["detail"] as? String) ?? (parsed?["title"] as? String)
        throw BillingError(message: detail ?? "Billing request failed (\(status))", status: status)
    }
    return try JSONDecoder().decode(T.self, from: data)
}

private func endpoint(_ base: String, _ path: String, _ query: [String: String] = [:]) throws -> URL {
    var trimmed = base
    while trimmed.hasSuffix("/") { trimmed.removeLast() }
    guard var components = URLComponents(string: trimmed + path) else { throw BillingError(message: "Invalid base URL", status: 0) }
    if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
    guard let url = components.url else { throw BillingError(message: "Invalid base URL", status: 0) }
    return url
}

/// Customer-side client for iOS and macOS apps (read-only): holds a customer token your backend minted,
/// never your secret key.
public struct CustomerClient {
    private let base: String
    private let token: String
    private let session: URLSession

    public init(baseUrl: String, customerToken: String, session: URLSession = .shared) {
        precondition(!customerToken.isEmpty, "customerToken is required")
        self.base = baseUrl
        self.token = customerToken
        self.session = session
    }

    public func check(_ featureKey: String) async throws -> Check {
        try await send(Check.self, session: session, method: "GET", url: endpoint(base, "/v1/public/entitlements/check", ["featureKey": featureKey]), headers: ["X-Customer-Token": token])
    }
}

/// Server-side client (Swift on the server): uses your secret key. Never embed it in an app.
public struct Billing {
    private let base: String
    private let headers: [String: String]
    private let session: URLSession

    public init(baseUrl: String, secretKey: String, organizationId: String, session: URLSession = .shared) {
        precondition(!secretKey.isEmpty && !organizationId.isEmpty, "secretKey and organizationId are required")
        self.base = baseUrl
        self.headers = ["Authorization": "Bearer \(secretKey)", "X-Organization-Id": organizationId]
        self.session = session
    }

    public func createCheckoutSession(planId: String, customerRef: String? = nil, email: String? = nil, name: String? = nil, quantity: Int? = nil, trialDays: Int? = nil) async throws -> CheckoutSession {
        var body: [String: Any] = ["planId": planId]
        if let customerRef { body["customerRef"] = customerRef }
        if let email { body["email"] = email }
        if let name { body["name"] = name }
        if let quantity { body["quantity"] = quantity }
        if let trialDays { body["trialDays"] = trialDays }
        return try await send(CheckoutSession.self, session: session, method: "POST", url: endpoint(base, "/v1/checkout-sessions"), headers: headers, body: body)
    }

    public func check(customerRef: String, featureKey: String) async throws -> Check {
        try await send(Check.self, session: session, method: "GET", url: endpoint(base, "/v1/entitlements/check", ["customerRef": customerRef, "featureKey": featureKey]), headers: headers)
    }

    /// Records usage atomically; the same idempotency key returns the first answer, so retries never double count.
    public func consume(subscriptionId: String, featureKey: String, quantity: Int, idempotencyKey: String) async throws -> Check {
        let id = subscriptionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? subscriptionId
        return try await send(Check.self, session: session, method: "POST", url: endpoint(base, "/v1/entitlements/consume/\(id)"), headers: headers,
                              body: ["featureKey": featureKey, "quantity": quantity, "idempotencyKey": idempotencyKey])
    }

    public func createCustomerToken(customerRef: String, ttlSeconds: Int = 900) async throws -> CustomerToken {
        try await send(CustomerToken.self, session: session, method: "POST", url: endpoint(base, "/v1/entitlements/customer-tokens"), headers: headers, body: ["customerRef": customerRef, "ttlSeconds": ttlSeconds])
    }
}

#if canImport(CryptoKit)
public enum Webhook {
    /// Verifies a Billing webhook. Pass the RAW body and the request headers (any name case).
    public static func verify(rawBody: String, headers: [String: String], secret: String, toleranceSeconds: Double = 300, now: Double = Date().timeIntervalSince1970) throws {
        let h = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        let signature = h["x-billbooks-signature"] ?? ""
        let timestamp = h["x-billbooks-timestamp"] ?? ""
        let nonce = h["x-billbooks-nonce"] ?? ""
        guard signature.hasPrefix("v1="), !timestamp.isEmpty, !nonce.isEmpty else { throw BillingError(message: "Missing webhook signature headers", status: 400) }
        guard let t = Double(timestamp), abs(now - t) <= toleranceSeconds else { throw BillingError(message: "Webhook timestamp is outside the allowed window", status: 400) }
        let mac = HMAC<SHA256>.authenticationCode(for: Data("\(timestamp).\(nonce).\(rawBody)".utf8), using: SymmetricKey(data: Data(secret.utf8)))
        let expected = mac.map { String(format: "%02x", $0) }.joined()
        let given = String(signature.dropFirst(3))
        var diff = expected.utf8.count == given.utf8.count ? 0 : 1
        for (a, b) in zip(expected.utf8, given.utf8) { diff |= Int(a ^ b) }
        guard diff == 0 else { throw BillingError(message: "Webhook signature does not match", status: 400) }
    }
}
#endif
