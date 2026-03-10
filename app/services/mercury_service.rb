# Service for interacting with the Mercury Bank API
# API docs: https://mercury.com/api/docs
class MercuryService
  MERCURY_API_BASE = "https://backend.mercury.com/api/v1"

  Result = Data.define(:success, :data, :error)

  def initialize(user)
    @user = user
    @api_token = user.mercury_api_token
    @account_id = user.mercury_account_id
  end

  # List Mercury accounts for the authenticated user.
  def list_accounts
    return credential_error unless credentials_present?

    response = get_request("/accounts")
    handle_response(response) do |body|
      JSON.parse(body)["accounts"] || []
    end
  end

  # Upload a single expense to Mercury as an electronic debit note.
  # expense: Expense AR object
  # receipt_data: optional hash { content:, content_type:, filename: }
  def upload_expense(expense, receipt_data: nil)
    return credential_error unless credentials_present?

    payload = build_expense_payload(expense)
    response = post_request("/accounts/#{@account_id}/transactions", payload)

    handle_response(response) do |body|
      parsed = JSON.parse(body)
      { mercury_transaction_id: parsed["id"] || parsed["transactionId"] }
    end
  end

  # Verify that the API token and account ID are valid.
  def verify_credentials
    return credential_error unless credentials_present?

    response = get_request("/accounts/#{@account_id}")
    handle_response(response) { |body| JSON.parse(body) }
  end

  private

  def credentials_present?
    @api_token.present? && @account_id.present?
  end

  def credential_error
    Result.new(success: false, data: nil, error: "Mercury credentials not configured")
  end

  def connection
    Faraday.new(url: MERCURY_API_BASE) do |f|
      f.headers["Authorization"] = "Bearer #{@api_token}"
      f.headers["Content-Type"] = "application/json"
      f.headers["Accept"] = "application/json"
      f.options.timeout = 30
      f.adapter Faraday.default_adapter
    end
  end

  def get_request(path)
    connection.get(path)
  rescue => e
    OpenStruct.new(success?: false, body: e.message, status: 0)
  end

  def post_request(path, payload)
    connection.post(path, payload.to_json)
  rescue => e
    OpenStruct.new(success?: false, body: e.message, status: 0)
  end

  def handle_response(response)
    if response.success?
      data = yield(response.body)
      Result.new(success: true, data: data, error: nil)
    else
      error_message = parse_error_message(response)
      Result.new(success: false, data: nil, error: error_message)
    end
  rescue JSON::ParserError => e
    Result.new(success: false, data: nil, error: "Invalid JSON response: #{e.message}")
  rescue => e
    Result.new(success: false, data: nil, error: "Mercury API error: #{e.message}")
  end

  def parse_error_message(response)
    body = JSON.parse(response.body) rescue {}
    message = body["message"] || body["error"] || body["detail"] || "HTTP #{response.status}"
    "Mercury API error (#{response.status}): #{message}"
  end

  def build_expense_payload(expense)
    {
      externalMemo: expense_memo(expense),
      amount: expense.amount,
      currency: expense.currency,
      date: expense.expense_date.iso8601,
      merchant: expense.merchant,
      category: expense.category,
      note: expense.description,
      expensifyTransactionId: expense.expensify_transaction_id,
      expensifyReportId: expense.expensify_report_id
    }.compact
  end

  def expense_memo(expense)
    parts = [ expense.merchant ]
    parts << expense.category if expense.category.present?
    parts << expense.expense_date.strftime("%Y-%m-%d")
    parts.join(" | ")
  end
end
