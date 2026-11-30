# Client for the Mercury API, limited to what the migration needs.
# Docs: https://docs.mercury.com/reference
#
# Expenses are recreated as reimbursement requests (POST /spend/reimbursements)
# and, when they were already paid back via Expensify, immediately marked as
# "paid outside Mercury" so Mercury never pays them out.
#
# This client deliberately has NO method for POST /account/{id}/transactions,
# which sends real money to a recipient.
class MercuryService
  PRODUCTION_BASE = "https://api.mercury.com/api/v1/".freeze
  SANDBOX_BASE = "https://api-sandbox.mercury.com/api/v1/".freeze

  MAX_ATTEMPTS = 3
  MERCHANT_MAX = 299
  NOTES_MAX = 5000

  Result = Data.define(:success, :data, :error, :status) do
    def initialize(success:, data: nil, error: nil, status: nil)
      super
    end
  end

  def initialize(user, stubs: nil, sleeper: ->(seconds) { sleep(seconds) })
    @api_token = user.mercury_api_token
    @base_url = user.mercury_sandbox? ? SANDBOX_BASE : PRODUCTION_BASE
    @stubs = stubs
    @sleeper = sleeper
  end

  # Validates the token with a read-only call. data = { account_count: }
  def verify_credentials
    return credential_error unless credentials_present?

    result = request(:get, "accounts")
    return result unless result.success
    Result.new(success: true, data: { account_count: Array(result.data["accounts"]).size })
  end

  # Custom categories usable on reimbursements. data = [{ "id", "name", ... }]
  def reimbursement_categories
    return credential_error unless credentials_present?

    categories = []
    cursor = nil
    loop do
      params = { limit: 1000 }
      params[:start_after] = cursor if cursor
      result = request(:get, "categories", params: params)
      return result unless result.success

      page = Array(result.data["categories"])
      categories.concat(page)
      cursor = result.data.dig("page", "nextPage")
      break if page.empty? || cursor.blank?
    end

    Result.new(success: true, data: categories.select { |c| c.fetch("visibleForReimbursements", true) })
  end

  # data = { "id" => reimbursement UUID }
  def create_reimbursement(amount_cents:, currency:, date_paid_for:, merchant_name:, notes: nil, category_id: nil, idempotency_key:)
    return credential_error unless credentials_present?

    body = {
      amount: (amount_cents.to_d / 100).to_f,
      currency: currency,
      datePaidFor: date_paid_for.iso8601,
      merchantName: merchant_name.to_s.truncate(MERCHANT_MAX),
      categoryId: category_id,
      notes: notes.presence&.truncate(NOTES_MAX)
    }.compact

    request(:post, "spend/reimbursements", body: body, idempotency_key: idempotency_key)
  end

  # Marks the reimbursement as paid outside Mercury (paymentStatus: paidOutsideMercury).
  def mark_reimbursement_paid(reimbursement_id, note:, idempotency_key:)
    return credential_error unless credentials_present?

    body = note.present? ? { note: note.truncate(NOTES_MAX) } : {}
    request(:post, "spend/reimbursements/#{escape(reimbursement_id)}/mark-paid", body: body, idempotency_key: idempotency_key)
  end

  def cancel_reimbursement(reimbursement_id, idempotency_key:)
    return credential_error unless credentials_present?

    request(:post, "spend/reimbursements/#{escape(reimbursement_id)}/cancel", idempotency_key: idempotency_key)
  end

  def get_reimbursement(reimbursement_id)
    return credential_error unless credentials_present?

    request(:get, "spend/reimbursements/#{escape(reimbursement_id)}")
  end

  private

  def credentials_present?
    @api_token.present?
  end

  def credential_error
    Result.new(success: false, error: "Mercury API token not configured")
  end

  def escape(id)
    ERB::Util.url_encode(id.to_s)
  end

  # Retries 429/5xx/network errors with backoff. POSTs carry an Idempotency-Key,
  # so retrying them cannot create duplicates.
  def request(method, path, params: nil, body: nil, idempotency_key: nil)
    attempts = 0
    loop do
      attempts += 1
      response = begin
        connection.run_request(method, path, body&.to_json, idempotency_key ? { "Idempotency-Key" => idempotency_key } : {}) do |req|
          req.params.update(params) if params
        end
      rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
        return Result.new(success: false, error: "Mercury API connection error: #{e.message}") if attempts >= MAX_ATTEMPTS
        @sleeper.call(2**attempts)
        next
      end

      if retryable_status?(response.status) && attempts < MAX_ATTEMPTS
        @sleeper.call(retry_delay(response, attempts))
        next
      end

      return build_result(response)
    end
  end

  def retryable_status?(status)
    status == 429 || status >= 500
  end

  def retry_delay(response, attempts)
    retry_after = response.headers["retry-after"].to_i
    retry_after.positive? ? [ retry_after, 60 ].min : 2**attempts
  end

  def build_result(response)
    if response.success?
      data = response.body.to_s.strip.empty? ? {} : JSON.parse(response.body)
      Result.new(success: true, data: data, status: response.status)
    else
      Result.new(success: false, error: error_message(response), status: response.status)
    end
  rescue JSON::ParserError => e
    Result.new(success: false, error: "Invalid JSON from Mercury: #{e.message}", status: response.status)
  end

  def error_message(response)
    body = begin
      JSON.parse(response.body.to_s)
    rescue JSON::ParserError
      {}
    end
    body = {} unless body.is_a?(Hash)
    detail = body["message"] || body["error"] || body["errors"] || body["detail"]
    detail = detail.to_json unless detail.nil? || detail.is_a?(String)
    hint = case response.status
    when 401 then " (check the API token)"
    when 403 then " (the token needs write access to reimbursements, and Mercury requires this server's IP to be whitelisted for write tokens)"
    else ""
    end
    "Mercury API error #{response.status}: #{detail.presence || response.reason_phrase || 'request failed'}#{hint}"
  end

  def connection
    @connection ||= Faraday.new(url: @base_url) do |f|
      f.headers["Authorization"] = "Bearer #{authorization_token}"
      f.headers["Content-Type"] = "application/json"
      f.headers["Accept"] = "application/json"
      f.options.timeout = 60
      f.options.open_timeout = 15
      @stubs ? f.adapter(:test, @stubs) : f.adapter(Faraday.default_adapter)
    end
  end

  # Mercury tokens look like "secret-token:mercury_production_...". Accept them
  # with or without the prefix.
  def authorization_token
    @api_token.start_with?("secret-token:") ? @api_token : "secret-token:#{@api_token}"
  end
end
