require "test_helper"

class ExpensifyServiceTest < ActiveSupport::TestCase
  # Subclass that short-circuits the HTTP post_request
  class FakeExpensifyService < ExpensifyService
    attr_writer :fake_response

    def post_request(params)
      @fake_response
    end
  end

  def setup
    @user = users(:alice)
    @service = FakeExpensifyService.new(@user)
  end

  def fake_response(success:, body:, status: 200)
    Struct.new(:success?, :body, :status).new(success, body, status)
  end

  test "verify_credentials returns error when credentials missing" do
    unconfigured = users(:bob)
    service = ExpensifyService.new(unconfigured)
    result = service.verify_credentials
    assert_not result.success
    assert_match(/not configured/, result.error)
  end

  test "fetch_expenses returns error when credentials missing" do
    unconfigured = users(:bob)
    service = ExpensifyService.new(unconfigured)
    result = service.fetch_expenses
    assert_not result.success
    assert_match(/not configured/, result.error)
  end

  test "fetch_expenses handles HTTP error" do
    @service.fake_response = fake_response(success: false, body: "", status: 500)
    result = @service.fetch_expenses
    assert_not result.success
    assert_match(/HTTP error/, result.error)
  end

  test "fetch_expenses handles FAILED response from Expensify" do
    @service.fake_response = fake_response(success: true, body: "FAILED: Invalid credentials")
    result = @service.fetch_expenses
    assert_not result.success
    assert_match(/Expensify API error/, result.error)
  end

  test "fetch_expenses parses valid CSV response" do
    csv_body = <<~CSV
      TransactionID,ReportID,Merchant,Amount,Currency,Date,Category,Description,ReceiptURL
      txn-123,rpt-456,Starbucks,5.50,USD,2024-03-01,Meals,Coffee,
    CSV

    @service.fake_response = fake_response(success: true, body: csv_body)
    result = @service.fetch_expenses
    assert result.success
    assert_equal 1, result.data.length
    expense = result.data.first
    assert_equal "txn-123", expense[:expensify_transaction_id]
    assert_equal "Starbucks", expense[:merchant]
    assert_equal 550, expense[:amount_cents]
    assert_equal "USD", expense[:currency]
  end

  test "download_receipt returns error for blank URL" do
    result = @service.download_receipt("")
    assert_not result.success
    assert_match(/No URL provided/, result.error)
  end

  test "download_receipt handles HTTP failure" do
    # Use a real service but stub Faraday at the connection level
    service = ExpensifyService.new(@user)
    # Test with a URL that won't connect in tests (wrapped in rescue in the service)
    result = service.download_receipt("http://localhost:99999/receipt.pdf")
    assert_not result.success
  end

  test "download_receipt returns error for nil URL" do
    result = @service.download_receipt(nil)
    assert_not result.success
  end
end
