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

  test "handles negative amounts (takes absolute value)" do
    csv = <<~CSV
      Merchant,Amount,Date
      Airline,-450.00,2024-03-01
    CSV

    result = CsvImportService.new(alice, csv).import
    assert result.success
    expense = alice.expenses.order(:created_at).last
    assert_equal 45000, expense.amount_cents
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
