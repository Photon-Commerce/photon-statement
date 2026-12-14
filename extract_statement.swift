// Extract structured data from bank and card statements using the Photon Commerce API.
//
// Submits a statement (PDF or image) and returns account details, balances,
// and a full transaction ledger including client name, bank name, account number,
// starting/ending balances, and all transactions (date, type, description, amount).
//
// Processing times (Managed Agents):
//   Trial accounts:  up to 24 hours
//   Production:      5 minutes to 24 hours
//
// AI extraction (seconds, no Managed Agents):
//   Contact support@photoncommerce.com to activate.
//   Once active, submit to /api/v4 instead of /api/pro.
//
// Requires: Swift 5.5+, Foundation (URLSession)
//
// Docs:    https://apidocs.photoncommerce.com
// Sandbox: https://sandbox-api.photoncommerce.com/api/v4/register (20 free calls)

import Foundation

let clientID  = "YOUR_CLIENT_ID"
let username  = "YOUR_USERNAME"
let apiKey    = "YOUR_API_KEY"
let password  = "YOUR_PASSWORD"
let secretKey = "YOUR_SECRET_KEY"

// Sandbox: https://sandbox-api.photoncommerce.com  (20 free calls, no card needed)
// Production: https://api.photoncommerce.com
let baseURL = "https://sandbox-api.photoncommerce.com"

func authHeaders() -> [String: String] {
    ["CLIENT-ID": clientID, "AUTHORIZATION": "apikey \(username):\(apiKey)",
     "PASSWORD": password, "SECRET-KEY": secretKey]
}

func submitStatement(
    fileURL: URL? = nil, docURL: String? = nil,
    webhookURL: String? = nil, authToken: String? = nil,
    id: String? = nil, subaccount: String? = nil,
    pageStart: Int? = nil, pageEnd: Int? = nil
) async throws -> String {
    guard fileURL != nil || docURL != nil else {
        throw NSError(domain: "PhotonError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Provide either fileURL or docURL."])
    }

    var components = URLComponents(string: "\(baseURL)/api/pro")!
    var queryItems = [URLQueryItem(name: "doctype", value: "statement")]
    if let docURL     { queryItems.append(URLQueryItem(name: "url",         value: docURL)) }
    if let webhookURL { queryItems.append(URLQueryItem(name: "webhook_url", value: webhookURL)) }
    if let authToken  { queryItems.append(URLQueryItem(name: "auth_token",  value: authToken)) }
    if let id         { queryItems.append(URLQueryItem(name: "ID",          value: id)) }
    if let subaccount { queryItems.append(URLQueryItem(name: "subaccount",  value: subaccount)) }
    if let pageStart  { queryItems.append(URLQueryItem(name: "page_start",  value: "\(pageStart)")) }
    if let pageEnd    { queryItems.append(URLQueryItem(name: "page_end",    value: "\(pageEnd)")) }
    components.queryItems = queryItems

    // For AI extraction (seconds), replace /api/pro with /api/v4 — contact support@photoncommerce.com to activate.
    var request = URLRequest(url: components.url!)
    request.httpMethod = "POST"
    for (k, v) in authHeaders() { request.setValue(v, forHTTPHeaderField: k) }

    if let fileURL {
        let boundary = "PhotonBoundary\(Int.random(in: 1_000_000...9_999_999))"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let fileData = try Data(contentsOf: fileURL)
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"pdf\"; filename=\"\(fileURL.lastPathComponent)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body
    }

    let (data, _) = try await URLSession.shared.data(for: request)
    let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    return json["photon_key"] as! String
}

func fetchResult(photonKey: String) async throws -> [String: Any] {
    var request = URLRequest(url: URL(string: "\(baseURL)/api/v4/json?photon_key=\(photonKey)")!)
    for (k, v) in authHeaders() { request.setValue(v, forHTTPHeaderField: k) }
    let (data, _) = try await URLSession.shared.data(for: request)
    let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    return json["data"] as? [String: Any] ?? [:]
}

func waitForResult(photonKey: String, pollInterval: UInt64 = 20, timeout: TimeInterval = 3600) async throws -> [String: Any] {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        let result = try await fetchResult(photonKey: photonKey)
        let status = result["Status"] as? String ?? ""
        if !status.isEmpty && status != "pending" && status != "processing" { return result }
        print("  Status: \(status.isEmpty ? "pending" : status) — retrying in \(pollInterval)s...")
        try await Task.sleep(nanoseconds: pollInterval * 1_000_000_000)
    }
    throw NSError(domain: "PhotonError", code: 2, userInfo: [NSLocalizedDescriptionKey: "Extraction not complete after \(timeout)s"])
}

Task {
    do {
        // --- Option A: submit from a local file ---
        let photonKey = try await submitStatement(fileURL: URL(fileURLWithPath: "statement.pdf"))

        // --- Option B: submit via a publicly accessible URL ---
        // let photonKey = try await submitStatement(docURL: "https://example.com/statement.pdf")

        print("Submitted. photon_key: \(photonKey)")
        print("Waiting for extraction to complete...")

        let result = try await waitForResult(photonKey: photonKey)

        print("\n--- Bank Statement Data ---")
        print("Client:           \(result["client_name"] ?? "")")
        print("Bank:             \(result["bank_name"] ?? "")")
        print("Account Number:   \(result["account_number"] ?? "")")
        print("Account Type:     \(result["account_type"] ?? "")")
        print("Period:           \(result["statement_start_date"] ?? "") → \(result["statement_end_date"] ?? "")")
        print("Starting Balance: \(result["starting_balance"] ?? "")")
        print("Ending Balance:   \(result["ending_balance"] ?? "")")
        print("Total Credits:    \(result["tot_credit"] ?? "")")
        print("Total Debits:     \(result["tot_debit"] ?? "")")

        if let transactions = result["transactions"] as? [[String: Any]], !transactions.isEmpty {
            print("\n--- Transactions (\(transactions.count)) ---")
            for t in transactions {
                print("  \(t["date"] ?? "")  \(t["type"] ?? "")  \(t["amount"] ?? "")  \(t["description"] ?? "")")
            }
        }
    } catch { print("Error: \(error)") }
}

RunLoop.main.run(until: Date(timeIntervalSinceNow: 7200))
