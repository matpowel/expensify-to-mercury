# Client for the Expensify Integration Server API.
# Docs: https://integrations.expensify.com/Integration-Server/doc/
#
# Exporting is a two-step process: a "file" job renders a Freemarker template
# over the matching reports and returns a generated file name, then a
# "download" job fetches that file. Report date filters may not span more than
# one year, so full-history exports are split into yearly windows.
class ExpensifyService
  API_URL = "https://integrations.expensify.com/Integration-Server/ExpensifyIntegrations".freeze

  # Every report state, so the full history is exported.
  REPORT_STATES = "OPEN,SUBMITTED,APPROVED,REIMBURSED,ARCHIVED".freeze

  # Documented limits: 5 requests / 10s and 20 requests / 60s.
  MIN_REQUEST_INTERVAL = 3.1
  RATE_LIMIT_BACKOFF = 60
  MAX_ATTEMPTS = 3

  Result = Data.define(:success, :data, :error)
  Error = Class.new(StandardError)

  CSV_HEADERS = %w[
    TransactionID ReportID ReportName ReportStatus Merchant AmountCents Currency
    Date Category Tag Comment Reimbursable ReceiptURL
  ].freeze

  # Freemarker template run by Expensify. Every text cell is quoted with embedded
  # quotes doubled, so merchants/comments containing commas, quotes or newlines
  # survive. Modified (edited) values win over originals, and convertedAmount
  # (in the report currency) wins when the expense was in a foreign currency —
  # the same precedence Expensify uses on its website.
  EXPORT_TEMPLATE = <<~'FTL'.freeze
    <#macro cell v><#if v?is_boolean>${v?string("true","false")}<#elseif v?is_number>${v?c}<#elseif v?is_date>${v?string("yyyy-MM-dd")}<#else>"${v?string?replace('"', '""')}"</#if></#macro>
    <#if (addHeader!true)>
    TransactionID,ReportID,ReportName,ReportStatus,Merchant,AmountCents,Currency,Date,Category,Tag,Comment,Reimbursable,ReceiptURL
    </#if>
    <#list reports as report>
    <#list report.transactionList as expense>
    <#if expense.modifiedMerchant?has_content><#assign merchant = expense.modifiedMerchant><#else><#assign merchant = expense.merchant!""></#if>
    <#if expense.convertedAmount?has_content><#assign amount = expense.convertedAmount><#assign currency = report.currency!"USD"><#elseif expense.modifiedAmount?has_content><#assign amount = expense.modifiedAmount><#assign currency = expense.currency!"USD"><#else><#assign amount = expense.amount!0><#assign currency = expense.currency!"USD"></#if>
    <#if expense.modifiedCreated?has_content><#assign created = expense.modifiedCreated><#else><#assign created = expense.created!""></#if>
    <@cell v=expense.transactionID!""/>,<@cell v=report.reportID!""/>,<@cell v=report.reportName!""/>,<@cell v=report.status!""/>,<@cell v=merchant/>,<@cell v=amount/>,<@cell v=currency/>,<@cell v=created/>,<@cell v=expense.category!""/>,<@cell v=expense.tag!""/>,<@cell v=expense.comment!""/>,<@cell v=expense.reimbursable!true/>,<@cell v=(expense.receiptObject.url)!""/>
    </#list>
    </#list>
  FTL

  # Split [start_date, end_date] into consecutive windows of at most one year.
  def self.date_windows(start_date, end_date)
    windows = []
    from = start_date.to_date
    last = end_date.to_date
    while from <= last
      to = [ from.next_year - 1, last ].min
      windows << [ from, to ]
      from = to + 1
    end
    windows
  end

  def initialize(user, stubs: nil, sleeper: ->(seconds) { sleep(seconds) })
    @partner_user_id = user.expensify_partner_user_id
    @partner_user_secret = user.expensify_partner_user_secret
    @stubs = stubs
    @sleeper = sleeper
    @last_request_at = nil
  end

  # Export every expense on reports created/submitted between start_date and
  # end_date. Yields (window_start, window_end, expenses_in_window) after each
  # yearly window so callers can report progress.
  # Returns Result with data = array of expense attribute hashes.
  def fetch_expenses(start_date:, end_date: Date.current)
    return failure("Expensify credentials not configured") unless credentials_present?

    expenses = {}
    self.class.date_windows(start_date, end_date).each do |from, to|
      rows = export_window(from, to)
      rows.each { |row| expenses[row[:expensify_transaction_id]] = row }
      yield(from, to, rows.size) if block_given?
    end

    Result.new(success: true, data: expenses.values, error: nil)
  rescue Error, Faraday::Error => e
    failure(e.message)
  end

  # Cheap authenticated call (policy list) to validate the credentials.
  def verify_credentials
    return failure("Expensify credentials not configured") unless credentials_present?

    body = request({ type: "get", inputSettings: { type: "policyList" } })
    policies = JSON.parse(body)["policyList"] || []
    Result.new(success: true, data: { policy_count: policies.size }, error: nil)
  rescue Error, Faraday::Error, JSON::ParserError => e
    failure(e.message)
  end

  # Parse the CSV produced by EXPORT_TEMPLATE into expense attribute hashes.
  def self.parse_export(csv_body)
    rows = CSV.parse(csv_body.to_s.strip, headers: true, skip_blanks: true)
    rows.filter_map do |row|
      transaction_id = row["TransactionID"].to_s.strip
      # Skip blanks and repeated header lines (Expensify may chunk large exports).
      next if transaction_id.blank? || transaction_id == "TransactionID"

      expense_date = parse_date(row["Date"])
      if expense_date.nil?
        Rails.logger.warn("[Expensify] Skipping transaction #{transaction_id}: unparseable date #{row['Date'].inspect}")
        next
      end

      report_status = row["ReportStatus"].to_s.strip.presence
      reimbursable = parse_boolean(row["Reimbursable"], default: true)

      {
        expensify_transaction_id: transaction_id,
        expensify_report_id: row["ReportID"].to_s.strip.presence,
        expensify_report_status: report_status,
        merchant: row["Merchant"].to_s.strip.presence || "Unknown merchant",
        amount_cents: parse_cents(row["AmountCents"]),
        currency: row["Currency"].to_s.strip.upcase.presence || "USD",
        expense_date: expense_date,
        category: row["Category"].to_s.strip.presence,
        description: description_for(row),
        receipt_url: row["ReceiptURL"].to_s.strip.presence,
        reimbursable: reimbursable,
        reimbursed_externally: !reimbursable || Expense.settled_report_status?(report_status)
      }
    end
  end

  def self.description_for(row)
    parts = []
    parts << row["Comment"].to_s.strip if row["Comment"].present?
    parts << "Tag: #{row['Tag'].to_s.strip}" if row["Tag"].present?
    parts << "Report: #{row['ReportName'].to_s.strip}" if row["ReportName"].present?
    parts.join("\n").presence
  end

  def self.parse_cents(value)
    cleaned = value.to_s.gsub(/[^0-9.\-]/, "")
    return 0 if cleaned.blank?
    BigDecimal(cleaned).round.to_i
  rescue ArgumentError
    0
  end

  def self.parse_date(value)
    return nil if value.blank?
    Date.parse(value.to_s)
  rescue Date::Error, ArgumentError
    nil
  end

  def self.parse_boolean(value, default:)
    case value.to_s.strip.downcase
    when "true", "yes", "1" then true
    when "false", "no", "0" then false
    else default
    end
  end

  private

  def credentials_present?
    @partner_user_id.present? && @partner_user_secret.present?
  end

  def failure(message)
    Result.new(success: false, data: nil, error: message)
  end

  def export_window(from, to)
    body = request(
      {
        type: "file",
        onReceive: { immediateResponse: [ "returnRandomFileName" ] },
        inputSettings: {
          type: "combinedReportData",
          reportState: REPORT_STATES,
          filters: { startDate: from.iso8601, endDate: to.iso8601 }
        },
        outputSettings: { fileExtension: "csv", fileBasename: "expensify_to_mercury" }
      },
      template: EXPORT_TEMPLATE
    )
    return [] if body == :no_reports

    file_name = extract_file_name(body)
    raise Error, "Expensify export returned no file name for #{from}..#{to}" if file_name.blank?

    csv = request({ type: "download", fileName: file_name, fileSystem: "integrationServer" })
    return [] if csv == :no_reports

    self.class.parse_export(csv)
  end

  def extract_file_name(body)
    text = body.to_s.strip
    if text.start_with?("{")
      json = JSON.parse(text)
      json["fileName"] || json["filename"]
    else
      text.presence
    end
  rescue JSON::ParserError
    nil
  end

  # POST a job to the Integration Server. Returns the response body, or
  # :no_reports when Expensify reports that nothing matched.
  def request(job, template: nil)
    job = job.merge(credentials: { partnerUserID: @partner_user_id, partnerUserSecret: @partner_user_secret })
    params = { requestJobDescription: job.to_json }
    params[:template] = template if template

    attempts = 0
    begin
      attempts += 1
      throttle!
      response = connection.post("", params)

      if response.status == 429
        raise Error, "Expensify rate limit exceeded" if attempts >= MAX_ATTEMPTS
        @sleeper.call(RATE_LIMIT_BACKOFF)
        raise RetryableError
      end
      raise Error, "Expensify HTTP error #{response.status}" unless response.success?

      check_api_error!(response.body.to_s)
    rescue RetryableError
      retry
    end
  end

  RetryableError = Class.new(StandardError)
  private_constant :RetryableError

  def check_api_error!(body)
    stripped = body.lstrip
    return body unless stripped.start_with?("{")

    json = JSON.parse(stripped)
    code = json["responseCode"]
    return body if code.nil? || code.to_i == 200

    message = json["responseMessage"].to_s
    return :no_reports if message.match?(/no (reports|data|expenses) (were )?found/i)
    raise Error, "Expensify API error #{code}: #{message.presence || 'unknown error'}"
  rescue JSON::ParserError
    body
  end

  def throttle!
    if @last_request_at
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - @last_request_at
      @sleeper.call(MIN_REQUEST_INTERVAL - elapsed) if elapsed < MIN_REQUEST_INTERVAL
    end
    @last_request_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def connection
    @connection ||= Faraday.new(url: API_URL) do |f|
      f.request :url_encoded
      f.options.timeout = 300
      f.options.open_timeout = 30
      @stubs ? f.adapter(:test, @stubs) : f.adapter(Faraday.default_adapter)
    end
  end
end
