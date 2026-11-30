require "test_helper"

class MercuryServiceTest < ActiveSupport::TestCase
  REIMBURSEMENT_ID = "5f1c2e1a-1111-4222-8333-444455556666".freeze

  setup do
    @stubs = Faraday::Adapter::Test::Stubs.new
    @sleeps = []
    @service = MercuryService.new(users(:alice), stubs: @stubs, sleeper: ->(s) { @sleeps << s })
  end

  def json(status, body, headers = {})
    [ status, { "Content-Type" => "application/json" }.merge(headers), body.to_json ]
  end

  test "returns error when token missing" do
    service = MercuryService.new(users(:bob))
    assert_not service.verify_credentials.success
    assert_match(/not configured/, service.create_reimbursement(amount_cents: 1, currency: "USD", date_paid_for: Date.current, merchant_name: "x", idempotency_key: "k").error)
  end

  test "verify_credentials lists accounts with the bearer token" do
    @stubs.get("/api/v1/accounts") do |env|
      assert_equal "Bearer secret-token:mercury_token_alice", env.request_headers["Authorization"]
      json(200, { accounts: [ { id: "a1" }, { id: "a2" } ], page: {} })
    end

    result = @service.verify_credentials
    assert result.success
    assert_equal 2, result.data[:account_count]
    @stubs.verify_stubbed_calls
  end

  test "adds the secret-token prefix when missing" do
    users(:alice).update!(mercury_api_token: "mercury_production_raw")
    service = MercuryService.new(users(:alice), stubs: @stubs)
    @stubs.get("/api/v1/accounts") do |env|
      assert_equal "Bearer secret-token:mercury_production_raw", env.request_headers["Authorization"]
      json(200, { accounts: [] })
    end
    assert service.verify_credentials.success
  end

  test "uses the sandbox host when enabled" do
    users(:alice).update!(mercury_sandbox: true)
    service = MercuryService.new(users(:alice), stubs: @stubs)
    @stubs.get("https://api-sandbox.mercury.com/api/v1/accounts") { json(200, { accounts: [] }) }
    assert service.verify_credentials.success
    @stubs.verify_stubbed_calls
  end

  test "create_reimbursement posts the expense with an idempotency key" do
    @stubs.post("/api/v1/spend/reimbursements") do |env|
      body = JSON.parse(env.body)
      assert_equal 450.0, body["amount"]
      assert_equal "USD", body["currency"]
      assert_equal "2024-03-04", body["datePaidFor"]
      assert_equal "Delta", body["merchantName"]
      assert_equal "cat-1", body["categoryId"]
      assert_equal "notes here", body["notes"]
      assert_equal "key-1", env.request_headers["Idempotency-Key"]
      json(200, { id: REIMBURSEMENT_ID })
    end

    result = @service.create_reimbursement(
      amount_cents: 45000, currency: "USD", date_paid_for: Date.new(2024, 3, 4),
      merchant_name: "Delta", notes: "notes here", category_id: "cat-1", idempotency_key: "key-1"
    )
    assert result.success
    assert_equal REIMBURSEMENT_ID, result.data["id"]
  end

  test "create_reimbursement truncates long merchant names and omits nil fields" do
    @stubs.post("/api/v1/spend/reimbursements") do |env|
      body = JSON.parse(env.body)
      assert_equal 299, body["merchantName"].length
      assert_not body.key?("categoryId")
      assert_not body.key?("notes")
      json(200, { id: REIMBURSEMENT_ID })
    end

    assert @service.create_reimbursement(amount_cents: 100, currency: "USD", date_paid_for: Date.current,
                                         merchant_name: "M" * 400, idempotency_key: "k").success
  end

  test "mark_reimbursement_paid posts to mark-paid and accepts 204" do
    @stubs.post("/api/v1/spend/reimbursements/#{REIMBURSEMENT_ID}/mark-paid") do |env|
      assert_equal({ "note" => "Paid via Expensify" }, JSON.parse(env.body))
      assert_equal "key-2", env.request_headers["Idempotency-Key"]
      [ 204, {}, "" ]
    end

    result = @service.mark_reimbursement_paid(REIMBURSEMENT_ID, note: "Paid via Expensify", idempotency_key: "key-2")
    assert result.success
    @stubs.verify_stubbed_calls
  end

  test "cancel_reimbursement posts to cancel" do
    @stubs.post("/api/v1/spend/reimbursements/#{REIMBURSEMENT_ID}/cancel") { [ 204, {}, "" ] }
    assert @service.cancel_reimbursement(REIMBURSEMENT_ID, idempotency_key: "k").success
    @stubs.verify_stubbed_calls
  end

  test "reimbursement_categories paginates and filters to reimbursement categories" do
    @stubs.get("/api/v1/categories") do |env|
      if env.params["start_after"] == "c2"
        json(200, { categories: [ { id: "c3", name: "Travel", visibleForReimbursements: true } ], page: {} })
      else
        json(200, { categories: [ { id: "c1", name: "Meals", visibleForReimbursements: true },
                                  { id: "c2", name: "Card only", visibleForReimbursements: false } ],
                    page: { nextPage: "c2" } })
      end
    end

    result = @service.reimbursement_categories
    assert result.success
    assert_equal %w[c1 c3], result.data.map { |c| c["id"] }
  end

  test "retries server errors and rate limits, honouring Retry-After" do
    calls = 0
    @stubs.post("/api/v1/spend/reimbursements") do
      calls += 1
      case calls
      when 1 then json(429, { message: "slow" }, "Retry-After" => "7")
      when 2 then json(502, { message: "bad gateway" })
      else json(200, { id: REIMBURSEMENT_ID })
      end
    end

    result = @service.create_reimbursement(amount_cents: 100, currency: "USD", date_paid_for: Date.current, merchant_name: "x", idempotency_key: "k")
    assert result.success
    assert_equal 3, calls
    assert_equal [ 7, 4 ], @sleeps
  end

  test "returns a helpful error for forbidden requests" do
    @stubs.post("/api/v1/spend/reimbursements") { json(403, { errors: { message: "Forbidden" } }) }

    result = @service.create_reimbursement(amount_cents: 100, currency: "USD", date_paid_for: Date.current, merchant_name: "x", idempotency_key: "k")
    assert_not result.success
    assert_equal 403, result.status
    assert_match(/403/, result.error)
    assert_match(/whitelist/, result.error)
  end

  test "never exposes a money-movement endpoint" do
    assert_not MercuryService.method_defined?(:create_transaction)
    assert_not MercuryService.private_method_defined?(:create_transaction)
    source = File.read(Rails.root.join("app/services/mercury_service.rb"))
    assert_no_match(%r{["']account/[^"']*/transactions}, source)
  end
end
