require "test_helper"

class CsvImportServiceTest < ActiveSupport::TestCase
  def alice
    users(:alice)
  end

  test "imports valid CSV with required columns" do
    csv = <<~CSV
      Merchant,Amount,Date
      Starbucks,5.50,2024-03-01
      Uber,12.00,2024-03-02
    CSV

    result = CsvImportService.new(alice, csv).import
    assert result.success
    assert_equal 2, result.imported
    assert_equal 0, result.skipped
    assert_empty result.errors
  end

  test "imports CSV with all columns" do
    csv = <<~CSV
      TransactionID,ReportID,Merchant,Amount,Currency,Date,Category,Description,ReceiptURL
      txn-abc,rpt-001,Amazon,99.99,USD,2024-03-10,Software,AWS bill,https://example.com/r.pdf
    CSV

    result = CsvImportService.new(alice, csv).import
    assert result.success
    assert_equal 1, result.imported

    expense = alice.expenses.find_by(expensify_transaction_id: "txn-abc")
    assert_not_nil expense
    assert_equal "Amazon", expense.merchant
    assert_equal 9999, expense.amount_cents
    assert_equal "USD", expense.currency
    assert_equal "Software", expense.category
    assert_equal "AWS bill", expense.description
    assert_equal "https://example.com/r.pdf", expense.receipt_url
  end

  test "skips rows with duplicate TransactionID" do
    # expenses(:flight) has expensify_transaction_id: exp-txn-001
    csv = <<~CSV
      TransactionID,Merchant,Amount,Date
      exp-txn-001,United Airlines,450.00,2024-01-14
      exp-txn-999,New Vendor,20.00,2024-01-16
    CSV

    result = CsvImportService.new(alice, csv).import
    assert result.success
    assert_equal 1, result.imported
    assert_equal 1, result.skipped
  end

  test "returns error for missing required columns" do
    csv = <<~CSV
      Date,Category
      2024-03-01,Meals
    CSV

    result = CsvImportService.new(alice, csv).import
    assert_not result.success
    assert_match(/missing required columns/i, result.errors.first)
  end

  test "returns error for rows without merchant" do
    csv = <<~CSV
      Merchant,Amount,Date
      ,5.50,2024-03-01
    CSV

    result = CsvImportService.new(alice, csv).import
    assert_not result.success
    assert_match(/Merchant is required/, result.errors.first)
  end

  test "returns error for rows with invalid amount" do
    csv = <<~CSV
      Merchant,Amount,Date
      Starbucks,not-a-number,2024-03-01
    CSV

    result = CsvImportService.new(alice, csv).import
    assert_not result.success
    assert_match(/Invalid amount/, result.errors.first)
  end

  test "returns error for rows with invalid date" do
    csv = <<~CSV
      Merchant,Amount,Date
      Starbucks,5.50,not-a-date
    CSV

    result = CsvImportService.new(alice, csv).import
    assert_not result.success
    assert_match(/Invalid date/, result.errors.first)
  end

  test "handles nil/blank CSV content" do
    result = CsvImportService.new(alice, "").import
    assert_not result.success
  end

  test "keeps the sign of negative (refund) amounts" do
    csv = <<~CSV
      Merchant,Amount,Date
      Airline,-450.00,2024-03-01
      Hotel,(12.50),2024-03-02
    CSV

    result = CsvImportService.new(alice, csv).import
    assert result.success
    assert_equal(-45000, alice.expenses.find_by(merchant: "Airline").amount_cents)
    assert_equal(-1250, alice.expenses.find_by(merchant: "Hotel").amount_cents)
  end

  test "accepts Expensify website export column names" do
    csv = <<~CSV
      Timestamp,Merchant,Amount,Category,Comment,Reimbursable,Receipt
      2024-02-03 10:15:00,Lyft,23.40,Travel,"Airport, late night",false,https://www.expensify.com/receipts/abc.jpg
    CSV

    result = CsvImportService.new(alice, csv).import
    assert result.success, result.errors.inspect
    expense = alice.expenses.find_by(merchant: "Lyft")
    assert_equal Date.new(2024, 2, 3), expense.expense_date
    assert_equal "Airport, late night", expense.description
    assert_equal "https://www.expensify.com/receipts/abc.jpg", expense.receipt_url
    assert_not expense.reimbursable?
    assert expense.reimbursed_externally?, "company-paid expenses are always marked paid"
  end

  test "uses ReportStatus to decide whether the expense was already reimbursed" do
    csv = <<~CSV
      Merchant,Amount,Date,ReportStatus
      Paid,10.00,2024-03-01,Reimbursed
      Closed,11.00,2024-03-01,Closed
      Waiting,12.00,2024-03-01,Approved
    CSV

    CsvImportService.new(alice, csv, already_reimbursed: false).import
    assert alice.expenses.find_by(merchant: "Paid").reimbursed_externally?
    assert alice.expenses.find_by(merchant: "Closed").reimbursed_externally?
    assert_not alice.expenses.find_by(merchant: "Waiting").reimbursed_externally?
  end

  test "already_reimbursed flag applies to rows without a report status" do
    csv = <<~CSV
      Merchant,Amount,Date
      Vendor,10.00,2024-03-01
    CSV

    CsvImportService.new(alice, csv, already_reimbursed: false).import
    assert_not alice.expenses.find_by(merchant: "Vendor").reimbursed_externally?
  end

  test "imports nothing when any row is invalid" do
    csv = <<~CSV
      Merchant,Amount,Date
      Good,10.00,2024-03-01
      Bad,abc,2024-03-01
    CSV

    assert_no_difference("Expense.count") do
      result = CsvImportService.new(alice, csv).import
      assert_not result.success
      assert_equal 0, result.imported
    end
  end

  test "handles a UTF-8 byte order mark" do
    csv = "\uFEFFMerchant,Amount,Date\nVendor,10.00,2024-03-01\n"
    result = CsvImportService.new(alice, csv).import
    assert result.success, result.errors.inspect
  end

  test "defaults currency to USD when not provided" do
    csv = <<~CSV
      Merchant,Amount,Date
      Vendor,10.00,2024-03-01
    CSV

    result = CsvImportService.new(alice, csv).import
    assert result.success
    expense = alice.expenses.order(:created_at).last
    assert_equal "USD", expense.currency
  end

  test "sets imported expenses to pending status" do
    csv = <<~CSV
      Merchant,Amount,Date
      Vendor,10.00,2024-03-01
    CSV

    CsvImportService.new(alice, csv).import
    expense = alice.expenses.order(:created_at).last
    assert expense.pending?
  end
end
