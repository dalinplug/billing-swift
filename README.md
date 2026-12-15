# DalinplugBilling

Dalinplug Billing SDK: sell plans, check what a customer's plan includes, count usage and verify webhooks.

Keep the secret API key on your server. Apps and browsers use a short-lived customer token instead.

## Install

```
.package(url: "https://github.com/dalinplug/billing-swift.git", from: "0.1.0")
```

## Use

```
let billing = Billing(baseUrl: "https://billing.dalinplug.com", secretKey: key, organizationId: "org_...")
let check = try await billing.check(customerRef: "customer@example.com", featureKey: "reports")
```

All languages and the REST contract: https://dalinplug.com (Billing, Developers).
