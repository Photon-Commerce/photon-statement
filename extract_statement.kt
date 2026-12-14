/**
 * Extract structured data from bank and card statements using the Photon Commerce API.
 *
 * Submits a statement (PDF or image) and returns account details, balances,
 * and a full transaction ledger including client name, bank name, account number,
 * starting/ending balances, and all transactions (date, type, description, amount).
 *
 * Processing times (Managed Agents):
 *   Trial accounts:  up to 24 hours
 *   Production:      5 minutes to 24 hours
 *
 * AI extraction (seconds, no Managed Agents):
 *   Contact support@photoncommerce.com to activate.
 *   Once active, submit to /api/v4 instead of /api/pro.
 *
 * Requires: OkHttp 4.x, org.json
 *   implementation("com.squareup.okhttp3:okhttp:4.12.0")
 *   implementation("org.json:json:20240303")
 *
 * Docs:    https://apidocs.photoncommerce.com
 * Sandbox: https://sandbox-api.photoncommerce.com/api/v4/register (20 free calls)
 */

import okhttp3.*
import org.json.JSONObject
import java.io.File
import java.util.concurrent.TimeUnit

const val CLIENT_ID  = "YOUR_CLIENT_ID"
const val USERNAME   = "YOUR_USERNAME"
const val API_KEY    = "YOUR_API_KEY"
const val PASSWORD   = "YOUR_PASSWORD"
const val SECRET_KEY = "YOUR_SECRET_KEY"

// Sandbox: https://sandbox-api.photoncommerce.com  (20 free calls, no card needed)
// Production: https://api.photoncommerce.com
const val BASE_URL = "https://sandbox-api.photoncommerce.com"

val client = OkHttpClient.Builder()
    .connectTimeout(30, TimeUnit.SECONDS)
    .readTimeout(30, TimeUnit.SECONDS)
    .build()

fun authBuilder(): Request.Builder = Request.Builder()
    .header("CLIENT-ID", CLIENT_ID)
    .header("AUTHORIZATION", "apikey $USERNAME:$API_KEY")
    .header("PASSWORD", PASSWORD)
    .header("SECRET-KEY", SECRET_KEY)

fun submitStatement(
    filePath: String? = null, url: String? = null,
    webhookUrl: String? = null, authToken: String? = null,
    id: String? = null, subaccount: String? = null,
    pageStart: Int? = null, pageEnd: Int? = null
): String {
    require(filePath != null || url != null) { "Provide either filePath or url." }

    // For AI extraction (seconds), replace /api/pro with /api/v4 — contact support@photoncommerce.com to activate.
    val urlBuilder = HttpUrl.parse("$BASE_URL/api/pro")!!.newBuilder()
        .addQueryParameter("doctype", "statement")
    url?.let        { urlBuilder.addQueryParameter("url", it) }
    webhookUrl?.let { urlBuilder.addQueryParameter("webhook_url", it) }
    authToken?.let  { urlBuilder.addQueryParameter("auth_token", it) }
    id?.let         { urlBuilder.addQueryParameter("ID", it) }
    subaccount?.let { urlBuilder.addQueryParameter("subaccount", it) }
    pageStart?.let  { urlBuilder.addQueryParameter("page_start", it.toString()) }
    pageEnd?.let    { urlBuilder.addQueryParameter("page_end", it.toString()) }

    val body: RequestBody = if (filePath != null) {
        MultipartBody.Builder().setType(MultipartBody.FORM)
            .addFormDataPart("pdf", File(filePath).name,
                RequestBody.create(MediaType.parse("application/octet-stream"), File(filePath)))
            .build()
    } else {
        RequestBody.create(null, ByteArray(0))
    }

    val request = authBuilder().url(urlBuilder.build()).post(body).build()
    val response = client.newCall(request).execute()
    return JSONObject(response.body()!!.string()).getString("photon_key")
}

fun fetchResult(photonKey: String): JSONObject {
    val url = HttpUrl.parse("$BASE_URL/api/v4/json")!!.newBuilder()
        .addQueryParameter("photon_key", photonKey).build()
    val request = authBuilder().url(url).get().build()
    val response = client.newCall(request).execute()
    return JSONObject(response.body()!!.string()).optJSONObject("data") ?: JSONObject()
}

fun waitForResult(photonKey: String, pollIntervalSec: Long = 20, timeoutSec: Long = 3600): JSONObject {
    val deadline = System.currentTimeMillis() + timeoutSec * 1000
    while (System.currentTimeMillis() < deadline) {
        val result = fetchResult(photonKey)
        val status = result.optString("Status", "")
        if (status.isNotEmpty() && status != "pending" && status != "processing") return result
        println("  Status: ${status.ifEmpty { "pending" }} — retrying in ${pollIntervalSec}s...")
        Thread.sleep(pollIntervalSec * 1000)
    }
    error("Extraction not complete after ${timeoutSec}s")
}

fun main() {
    // --- Option A: submit from a local file ---
    val photonKey = submitStatement(filePath = "statement.pdf")

    // --- Option B: submit via a publicly accessible URL ---
    // val photonKey = submitStatement(url = "https://example.com/statement.pdf")

    println("Submitted. photon_key: $photonKey")
    println("Waiting for extraction to complete...")

    val result = waitForResult(photonKey)

    println("\n--- Bank Statement Data ---")
    println("Client:           ${result.optString("client_name")}")
    println("Bank:             ${result.optString("bank_name")}")
    println("Account Number:   ${result.optString("account_number")}")
    println("Account Type:     ${result.optString("account_type")}")
    println("Period:           ${result.optString("statement_start_date")} → ${result.optString("statement_end_date")}")
    println("Starting Balance: ${result.opt("starting_balance")}")
    println("Ending Balance:   ${result.opt("ending_balance")}")
    println("Total Credits:    ${result.opt("tot_credit")}")
    println("Total Debits:     ${result.opt("tot_debit")}")

    val transactions = result.optJSONArray("transactions")
    if (transactions != null && transactions.length() > 0) {
        println("\n--- Transactions (${transactions.length()}) ---")
        for (i in 0 until transactions.length()) {
            val t = transactions.getJSONObject(i)
            println("  ${t.optString("date")}  ${t.optString("type")}  ${t.opt("amount")}  ${t.optString("description")}")
        }
    }
}
