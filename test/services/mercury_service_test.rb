require "test_helper"

class MercuryServiceTest < ActiveSupport::TestCase
  # Subclass that short-circuits the HTTP requests
  class FakeMercuryService < MercuryService
    attr_writer :fake_get_response, :fake_post_response

    def get_request(path)
      @fake_get_response
    end

    def post_request(path, payload)
      @fake_post_response
    end
  end

  def setup
    @user = users(:alice)
    @service = FakeMercuryService.new(@user)
  end

  def fake_response(success:, body:, status: 200)
    Struct.new(:success?, :body, :status).new(success, body, status)
  end

  test "returns error when credentials missing" do
    unconfigured = users(:bob)
    service = MercuryService.new(unconfigured)
    result = service.verify_credentials
    assert_not result.success
    assert_match(/not configured/, result.error)
  end

  test "list_accounts returns error when credentials missing" do
    service = MercuryService.new(users(:bob))
    result = service.list_accounts
    assert_not result.success
  end

  test "upload_expense returns error when credentials missing" do
    service = MercuryService.new(users(:bob))
    result = service.upload_expense(expenses(:coffee))
    assert_not result.success
  end

  test "verify_credentials returns success on valid response" do
    @service.fake_get_response = fake_response(
      success: true,
      body: '{"id":"acc-alice-001","name":"Checking"}'
    )
    result = @service.verify_credentials
    assert result.success
    assert_equal "acc-alice-001", result.data["id"]
  end

  test "verify_credentials returns error on API failure" do
    @service.fake_get_response = fake_response(
      success: false,
      body: '{"message":"Unauthorized"}',
      status: 401
    )
    result = @service.verify_credentials
    assert_not result.success
    assert_match(/401/, result.error)
  end

  test "upload_expense returns success with mercury_transaction_id" do
    expense = expenses(:coffee)
    @service.fake_post_response = fake_response(
      success: true,
      body: '{"id":"merc-new-txn","status":"pending"}',
      status: 201
    )
    result = @service.upload_expense(expense)
    assert result.success
    assert_equal "merc-new-txn", result.data[:mercury_transaction_id]
  end

  test "upload_expense returns error on API failure" do
    expense = expenses(:coffee)
    @service.fake_post_response = fake_response(
      success: false,
      body: '{"message":"Bad Request"}',
      status: 400
    )
    result = @service.upload_expense(expense)
    assert_not result.success
    assert_match(/400/, result.error)
  end

  test "list_accounts parses accounts array from response" do
    @service.fake_get_response = fake_response(
      success: true,
      body: '{"accounts":[{"id":"acc-1","name":"Checking"},{"id":"acc-2","name":"Savings"}]}'
    )
    result = @service.list_accounts
    assert result.success
    assert_equal 2, result.data.length
    assert_equal "acc-1", result.data.first["id"]
  end
end
