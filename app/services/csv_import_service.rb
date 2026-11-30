# Imports expenses from a CSV file — either this app's own export format or
# Expensify's default website CSV export ("Timestamp", "Comment", "Receipt", ...).
class CsvImportService
  Result = Data.define(:success, :imported, :skipped, :errors)

  # Canonical column => accepted header names (case-insensitive).
  COLUMN_ALIASES = {
    merchant: [ "Merchant" ],
    amount: [ "Amount" ],
    date: [ "Date", "Timestamp" ],
    currency: [ "Currency" ],
    category: [ "Category" ],
    description: [ "Description", "Comment" ],
    receipt_url: [ "ReceiptURL", "Receipt", "Receipt URL" ],
    transaction_id: [ "TransactionID", "Transaction ID" ],
    report_id: [ "ReportID", "Report ID" ],
    report_status: [ "ReportStatus", "Report Status", "Status" ],
    reimbursable: [ "Reimbursable" ]
  }.freeze

  REQUIRED_COLUMNS = %i[merchant amount date].freeze

  # already_reimbursed: applies to rows without a ReportStatus column value.
  # When true, the Mercury reimbursement is marked "paid outside Mercury".
  def initialize(user, csv_content, already_reimbursed: true)
    @user = user
    @csv_content = csv_content.to_s
    @already_reimbursed = already_reimbursed
  end

  def import
    rows = parse_csv
    return failure("Invalid or empty CSV file") if rows.nil? || rows.headers.compact.empty?

    @columns = resolve_columns(rows.headers)
    missing = REQUIRED_COLUMNS.reject { |c| @columns[c] }
    if missing.any?
      names = missing.map { |c| COLUMN_ALIASES[c].first }
      return failure("CSV missing required columns: #{names.join(', ')}")
    end

    imported = 0
    skipped = 0
    errors = []

    Expense.transaction do
      rows.each_with_index do |row, idx|
        case (result = import_row(row, idx + 2)) # +2: 1-based plus header row
        when :imported then imported += 1
        when :skipped then skipped += 1
        else errors << result
        end
      end
      # All-or-nothing: a CSV with bad rows imports nothing, so it can be fixed and re-uploaded.
      raise ActiveRecord::Rollback if errors.any?
    end

    imported = 0 if errors.any?
    Result.new(success: errors.empty?, imported: imported, skipped: skipped, errors: errors)
  end

  private

  def failure(message)
    Result.new(success: false, imported: 0, skipped: 0, errors: [ message ])
  end

  def parse_csv
    content = @csv_content.dup.force_encoding("UTF-8")
    content = content.delete_prefix("﻿") if content.valid_encoding?
    return nil if content.strip.empty?
    CSV.parse(content, headers: true, skip_blanks: true, strip: true)
  rescue CSV::MalformedCSVError, ArgumentError, Encoding::CompatibilityError
    nil
  end

  def resolve_columns(headers)
    lookup = headers.compact.index_by { |h| h.to_s.strip.downcase }
    COLUMN_ALIASES.transform_values do |aliases|
      aliases.lazy.map { |name| lookup[name.downcase] }.find(&:itself)
    end
  end

  def value(row, column)
    header = @columns[column]
    header ? row[header].to_s.strip.presence : nil
  end

  def import_row(row, line_number)
    transaction_id = value(row, :transaction_id)
    return :skipped if transaction_id && @user.expenses.exists?(expensify_transaction_id: transaction_id)

    merchant = value(row, :merchant)
    amount_cents = parse_amount_cents(value(row, :amount))
    expense_date = parse_date(value(row, :date))

    return "Row #{line_number}: Merchant is required" if merchant.blank?
    return "Row #{line_number}: Invalid amount '#{value(row, :amount)}'" if amount_cents.nil?
    return "Row #{line_number}: Invalid date '#{value(row, :date)}'" if expense_date.nil?

    report_status = value(row, :report_status)
    reimbursable = ExpensifyService.parse_boolean(value(row, :reimbursable), default: true)
    reimbursed_externally =
      if !reimbursable
        true
      elsif report_status
        Expense.settled_report_status?(report_status)
      else
        @already_reimbursed
      end

    expense = @user.expenses.build(
      expensify_transaction_id: transaction_id,
      expensify_report_id: value(row, :report_id),
      expensify_report_status: report_status,
      merchant: merchant,
      amount_cents: amount_cents,
      currency: value(row, :currency) || "USD",
      expense_date: expense_date,
      category: value(row, :category),
      description: value(row, :description),
      receipt_url: value(row, :receipt_url),
      reimbursable: reimbursable,
      reimbursed_externally: reimbursed_externally,
      status: :pending
    )

    expense.save ? :imported : "Row #{line_number}: #{expense.errors.full_messages.join(', ')}"
  end

  # Signed cents; "(12.50)" accounting notation is negative.
  def parse_amount_cents(amount_str)
    return nil if amount_str.blank?
    negative = amount_str.match?(/\A\s*\(.*\)\s*\z/)
    cleaned = amount_str.gsub(/[^0-9.\-]/, "")
    return nil unless cleaned.match?(/\A-?\d*\.?\d+\z/)
    cents = (BigDecimal(cleaned) * 100).round.to_i
    negative ? -cents.abs : cents
  rescue ArgumentError
    nil
  end

  def parse_date(date_str)
    return nil if date_str.blank?
    Date.parse(date_str)
  rescue Date::Error, ArgumentError
    nil
  end
end
