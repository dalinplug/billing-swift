import Foundation
import XCTest
@testable import DalinplugBilling

final class SdkTests: XCTestCase {
    private func base() throws -> String {
        guard let url = ProcessInfo.processInfo.environment["MOCK_URL"], !url.isEmpty else { throw XCTSkip("MOCK_URL not set; run through conformance/with-mock.sh") }
        return url + "/"
    }

    func testCustomerClientSendsOnlyTheToken() async throws {
        let client = CustomerClient(baseUrl: try base(), customerToken: "cat_ok")
        let check = try await client.check("export.pdf")
        XCTAssertTrue(check.allowed)
        XCTAssertEqual(check.remaining, 3)
        do {
            _ = try await CustomerClient(baseUrl: try base(), customerToken: "cat_bad").check("x")
            XCTFail("expected 401")
        } catch let error as BillingError {
            XCTAssertEqual(error.status, 401)
        }
    }

    func testServerClientRoutes() async throws {
        let billing = Billing(baseUrl: try base(), secretKey: "bb_live_secret", organizationId: "org_1")
        let session = try await billing.createCheckoutSession(planId: "plan_1", customerRef: "u1", email: "a@b.co")
        XCTAssertEqual(session.payUrl, "https://pay.example/pay/inv_1/sig")
        let usage = try await billing.consume(subscriptionId: "sub_1", featureKey: "api.calls", quantity: 3, idempotencyKey: "idem-1")
        XCTAssertEqual(usage.consumed, 3)
        let token = try await billing.createCustomerToken(customerRef: "u1", ttlSeconds: 600)
        XCTAssertEqual(token.token, "cat_test")
        let check = try await billing.check(customerRef: "u 1", featureKey: "export.pdf")
        XCTAssertTrue(check.allowed)
    }

    func testWebhookVerification() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("conformance/vectors.json")
        let v = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let headers = ["X-BillBooks-Signature": v["signatureHeader"] as! String, "x-billbooks-timestamp": v["timestamp"] as! String, "X-BILLBOOKS-NONCE": v["nonce"] as! String]
        let payload = v["payload"] as! String, secret = v["secret"] as! String
        let valid = (v["validAt"] as! NSNumber).doubleValue, expired = (v["expiredAt"] as! NSNumber).doubleValue
        try Webhook.verify(rawBody: payload, headers: headers, secret: secret, now: valid)
        XCTAssertThrowsError(try Webhook.verify(rawBody: payload + " ", headers: headers, secret: secret, now: valid))
        XCTAssertThrowsError(try Webhook.verify(rawBody: payload, headers: headers, secret: secret, now: expired))
        XCTAssertThrowsError(try Webhook.verify(rawBody: payload, headers: [:], secret: secret, now: valid))
    }
}
