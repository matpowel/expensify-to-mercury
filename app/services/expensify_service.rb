# Service for interacting with the Expensify Integration Server API
# API docs: https://integrations.expensify.com/Integration-Server/doc/
class ExpensifyService
  EXPENSIFY_API_URL = "https://integrations.expensify.com/Integration-Server/doc/"

  Result = Data.define(:success, :data, :error)

  def initialize(user)
    @user = user
    @partner_user_id = user.expensify_partner_user_id
    @partner_user_secret = user.expensify_partner_user_secret
  end

  # Fetch expense reports from Expensify.
  # Returns Result with data = array of expense hashes.
  def fetch_expenses(start_date: nil, end_date: nil)
    return Result.new(success: false, data: nil, error: "Expensify credentials not configured") unless credentials_present?

    job_description = build_export_job(start_date: start_date, end_date: end_date)

    response = post_request(requestJobDescription: job_description.to_json)

    if response.success?
      body = response.body
      # Expensify returns CSV data for export jobs
      if body.start_with?("FAILED") || body.start_with?("INVALID")
        Result.new(success: false, data: nil, error: "Expensify API error: #{body}")
      else
        expenses = parse_csv_export(body)
        Result.new(success: true, data: expenses, error: nil)
      end
    else
      Result.new(success: false, data: nil, error: "Expensify API HTTP error: #{response.status}")
    end
  rescue => e
    Result.new(success: false, data: nil, error: "Expensify API exception: #{e.message}")
  end

  # Download a receipt file from a URL.
  # Returns Result with data = { content: binary, content_type: string, filename: string }
  def download_receipt(url)
    return Result.new(success: false, data: nil, error: "No URL provided") if url.blank?

    conn = Faraday.new do |f|
      f.options.timeout = 30
      f.adapter Faraday.default_adapter
    end

    response = conn.get(url)

    if response.success?
      content_type = response.headers["content-type"] || "application/octet-stream"
      filename = extract_filename(url, content_type)
      Result.new(
        success: true,
        data: { content: response.body, content_type: content_type, filename: filename },
        error: nil
      )
    else
      Result.new(success: false, data: nil, error: "Failed to download receipt: HTTP #{response.status}")
    end
  rescue => e
    Result.new(success: false, data: nil, error: "Receipt download exception: #{e.message}")
  end

  # Verify credentials by making a lightweight API call.
  def verify_credentials
    return Result.new(success: false, data: nil, error: "Credentials not configured") unless credentials_present?

    job_description = {
      type: "get",
      credentials: { partnerUserID: @partner_user_id, partnerUserSecret: @partner_user_secret },
      onReceive: { immediateResponse: [ "returnRandomFileName" ] },
      inputSettings: { type: "policyList" }
    }

    response = post_request(requestJobDescription: job_description.to_json)
    if response.success? && !response.body.start_with?("INVALID")
      Result.new(success: true, data: nil, error: nil)
    else
      Result.new(success: false, data: nil, error: "Invalid Expensify credentials")
    end
  rescue => e
    Result.new(success: false, data: nil, error: e.message)
  end

  private

  def credentials_present?
    @partner_user_id.present? && @partner_user_secret.present?
  end

  def post_request(params)
    conn = Faraday.new(url: EXPENSIFY_API_URL) do |f|
      f.options.timeout = 60
      f.adapter Faraday.default_adapter
    end
    conn.post("", params)
  end

  def build_export_job(start_date: nil, end_date: nil)
    filters = {}
    filters[:startDate] = start_date.to_s if start_date
    filters[:endDate] = end_date.to_s if end_date

    {
      type: "file",
      credentials: {
        partnerUserID: @partner_user_id,
        partnerUserSecret: @partner_user_secret
      },
      onReceive: { immediateResponse: [ "returnRandomFileName" ] },
      inputSettings: {
        type: "combinedReportData",
        reportState: "SUBMITTED",
        filters: filters.presence || {}
      },
      outputSettings: {
        fileExtension: "csv",
        fileBasename: "expensify_export"
      },
      exportFile: build_csv_template
    }
  end

  # Build Expensify Freemarker CSV export template
  def build_csv_template
    <<~TEMPLATE
      TransactionID,ReportID,Merchant,Amount,Currency,Date,Category,Description,ReceiptURL
      <#list reports as report><#list report.transactionList as expense>
      ${expense.transactionID},${report.reportID},${expense.merchant},${expense.amount},${expense.currency},${expense.created},${expense.category},${expense.comment},${expense.receiptURL}
      </#list></#list>
    TEMPLATE
  end

  def parse_csv_export(csv_body)
    require "csv"
    expenses = []
    CSV.parse(csv_body, headers: true, skip_blanks: true) do |row|
      next if row["TransactionID"].blank?
      expenses << {
        expensify_transaction_id: row["TransactionID"]&.strip,
        expensify_report_id: row["ReportID"]&.strip,
        merchant: row["Merchant"]&.strip || "Unknown",
        amount_cents: parse_amount_cents(row["Amount"]),
        currency: (row["Currency"]&.strip || "USD").upcase,
        expense_date: parse_date(row["Date"]),
        category: row["Category"]&.strip,
        description: row["Description"]&.strip,
        receipt_url: row["ReceiptURL"]&.strip
      }.compact
    end
    expenses
  rescue CSV::MalformedCSVError => e
    Rails.logger.error("CSV parse error: #{e.message}")
    []
  end

  def parse_amount_cents(amount_str)
    return 0 if amount_str.blank?
    # Expensify amounts are in dollars with sign (negative = expense)
    dollars = amount_str.to_f.abs
    (dollars * 100).round
  end

  def parse_date(date_str)
    return Date.today if date_str.blank?
    Date.parse(date_str)
  rescue Date::Error
    Date.today
  end

  def extract_filename(url, content_type)
    uri_path = URI.parse(url).path rescue url
    name = File.basename(uri_path).presence || "receipt"
    ext = case content_type.split(";").first.strip
    when "image/jpeg" then ".jpg"
    when "image/png" then ".png"
    when "application/pdf" then ".pdf"
    else File.extname(name).presence || ".bin"
    end
    name.include?(".") ? name : "#{name}#{ext}"
  rescue
    "receipt.bin"
  end
end
