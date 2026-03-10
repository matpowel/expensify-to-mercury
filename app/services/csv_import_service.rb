# Service for parsing Expensify-style CSV uploads and creating Expense records
class CsvImportService
  Result = Data.define(:success, :imported, :skipped, :errors)

  REQUIRED_HEADERS = %w[Merchant Amount Date].freeze

  def initialize(user, csv_content)
    @user = user
    @csv_content = csv_content
  end

  def import
    rows = parse_csv
    return Result.new(success: false, imported: 0, skipped: 0, errors: [ "Invalid or empty CSV file" ]) if rows.nil?

    missing = REQUIRED_HEADERS - rows.headers.map(&:to_s)
    if missing.any?
      return Result.new(
        success: false, imported: 0, skipped: 0,
        errors: [ "CSV missing required columns: #{missing.join(', ')}" ]
      )
    end

    imported = 0
    skipped  = 0
    errors   = []

    rows.each_with_index do |row, idx|
      result = import_row(row, idx + 2) # +2 for 1-based + header row
      case result
      when :imported then imported += 1
      when :skipped  then skipped  += 1
      when String    then errors << result
      end
    end

    Result.new(success: errors.empty?, imported: imported, skipped: skipped, errors: errors)
  end

  private

  def parse_csv
    require "csv"
    CSV.parse(@csv_content, headers: true, skip_blanks: true, strip: true)
  rescue CSV::MalformedCSVError, ArgumentError
    nil
  end

  def import_row(row, line_number)
    transaction_id = row["TransactionID"]&.strip

    # Skip rows that are already imported (dedup by expensify_transaction_id)
    if transaction_id.present?
      existing = @user.expenses.find_by(expensify_transaction_id: transaction_id)
      return :skipped if existing
    end

    amount_cents = parse_amount_cents(row["Amount"])
    expense_date = parse_date(row["Date"])

    merchant = row["Merchant"]&.strip
    return "Row #{line_number}: Merchant is required" if merchant.blank?
    return "Row #{line_number}: Invalid amount '#{row['Amount']}'" if amount_cents.nil?
    return "Row #{line_number}: Invalid date '#{row['Date']}'" if expense_date.nil?

    expense = @user.expenses.build(
      expensify_transaction_id: transaction_id,
      expensify_report_id: row["ReportID"]&.strip,
      merchant: merchant,
      amount_cents: amount_cents,
      currency: (row["Currency"]&.strip || "USD").upcase,
      expense_date: expense_date,
      category: row["Category"]&.strip,
      description: row["Description"]&.strip,
      receipt_url: row["ReceiptURL"]&.strip,
      status: :pending
    )

    if expense.save
      :imported
    else
      "Row #{line_number}: #{expense.errors.full_messages.join(', ')}"
    end
  end

  def parse_amount_cents(amount_str)
    return nil if amount_str.blank?
    cleaned = amount_str.to_s.gsub(/[^0-9.\-]/, "")
    # Return nil if no digits remain after stripping
    return nil if cleaned.blank? || cleaned.gsub(/[^0-9]/, "").empty?
    (cleaned.to_f.abs * 100).round
  rescue
    nil
  end

  def parse_date(date_str)
    return nil if date_str.blank?
    Date.parse(date_str)
  rescue Date::Error, ArgumentError
    nil
  end
end
