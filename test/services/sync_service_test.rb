require "test_helper"

class SyncServiceTest < ActiveSupport::TestCase
  Result = MercuryService::Result

  # In-memory stand-in for MercuryService that records calls.
  class FakeMercury
    attr_reader :calls
    attr_accessor :fail_create, :fail_mark_paid, :fail_cancel, :categories

    def initialize
      @calls = []
      @counter = 0
      @categories = [ { "id" => "cat-travel", "name" => "Travel" } ]
    end

    def reimbursement_categories
      Result.new(success: true, data: categories)
    end

    def create_reimbursement(**args)
      @calls << [ :create, args ]
      return Result.new(success: false, error: "create failed") if fail_create
      @counter += 1
      Result.new(success: true, data: { "id" => "reimb-#{@counter}" })
    end

    def mark_reimbursement_paid(id, note:, idempotency_key:)
      @calls << [ :mark_paid, id, note ]
      fail_mark_paid ? Result.new(success: false, error: "mark failed") : Result.new(success: true, data: {})
    end

    def cancel_reimbursement(id, idempotency_key:)
      @calls << [ :cancel, id ]
      fail_cancel ? Result.new(success: false, error: "cancel failed") : Result.new(success: true, data: {})
    end

    def names
      calls.map(&:first)
    end
  end

  class FakeExpensify
    def initialize(rows, error: nil)
      @rows = rows
      @error = error
    end

    attr_reader :requested_start

    def fetch_expenses(start_date:)
      @requested_start = start_date
      return ExpensifyService::Result.new(success: false, data: nil, error: @error) if @error
      yield(start_date, Date.current, @rows.size)
      ExpensifyService::Result.new(success: true, data: @rows, error: nil)
    end
  end

  def expensify_row(id, overrides = {})
    {
      expensify_transaction_id: id, expensify_report_id: "R-#{id}", expensify_report_status: "Reimbursed",
      merchant: "Merchant #{id}", amount_cents: 1234, currency: "USD", expense_date: Date.new(2023, 5, 1),
      category: "Travel", description: "Trip", receipt_url: "https://www.expensify.com/receipts/#{id}.jpg",
      reimbursable: true, reimbursed_externally: true
    }.merge(overrides)
  end

  setup do
    @user = users(:alice)
    @user.expenses.delete_all
    @mercury = FakeMercury.new
    @log = @user.sync_logs.create!(kind: "expensify", status: :queued)
  end

  def run_import(rows)
    @expensify = FakeExpensify.new(rows)
    SyncService.new(@user, @log, expensify: @expensify, mercury: @mercury).run_expensify_import
  end

  test "creates reimbursements for reimbursed expenses and marks them paid outside Mercury" do
    run_import([ expensify_row("t1") ])

    expense = @user.expenses.find_by!(expensify_transaction_id: "t1")
    assert expense.synced?
    assert_equal "reimb-1", expense.mercury_reimbursement_id
    assert_not_nil expense.mercury_marked_paid_at
    assert_equal %i[create mark_paid], @mercury.names

    _, args = @mercury.calls.first
    assert_equal 1234, args[:amount_cents]
    assert_equal "cat-travel", args[:category_id]
    assert_includes args[:notes], "Receipt: https://www.expensify.com/receipts/t1.jpg"
    assert_includes args[:notes], "Expensify report R-t1 (Reimbursed)"
    assert_match(/\A[0-9a-f-]{36}-create\z/, args[:idempotency_key])

    assert @log.reload.completed?
    assert_equal 1, @log.expenses_fetched
    assert_equal 1, @log.expenses_synced
    assert_equal User::DEFAULT_HISTORY_START, @expensify.requested_start
  end

  test "skips unreimbursed expenses by default" do
    run_import([ expensify_row("t1", expensify_report_status: "Approved", reimbursed_externally: false) ])

    expense = @user.expenses.find_by!(expensify_transaction_id: "t1")
    assert expense.skipped?
    assert_match(/not reimbursed yet/, expense.status_message)
    assert_empty @mercury.calls
    assert_equal 1, @log.reload.expenses_skipped
  end

  test "sends unreimbursed expenses as open reimbursements when enabled" do
    @user.update!(import_unreimbursed: true)
    run_import([ expensify_row("t1", expensify_report_status: "Approved", reimbursed_externally: false) ])

    expense = @user.expenses.find_by!(expensify_transaction_id: "t1")
    assert expense.synced?
    assert_nil expense.mercury_marked_paid_at
    assert_equal %i[create], @mercury.names, "must not be marked paid"
  end

  test "company-paid expenses are always marked paid, or skipped when configured" do
    run_import([ expensify_row("t1", reimbursable: false, expensify_report_status: "Approved", reimbursed_externally: true) ])
    assert_equal %i[create mark_paid], @mercury.names

    @user.update!(skip_non_reimbursable: true)
    @mercury.calls.clear
    run_import([ expensify_row("t2", reimbursable: false, reimbursed_externally: true) ])
    assert @user.expenses.find_by!(expensify_transaction_id: "t2").skipped?
    assert_empty @mercury.calls
  end

  test "skips refunds and zero amounts" do
    run_import([ expensify_row("t1", amount_cents: -500), expensify_row("t2", amount_cents: 0) ])
    assert_equal %w[skipped skipped], @user.expenses.reload.map(&:status)
    assert_empty @mercury.calls
  end

  test "is idempotent: a second run does not recreate synced expenses" do
    run_import([ expensify_row("t1") ])
    @mercury.calls.clear
    run_import([ expensify_row("t1"), expensify_row("t2") ])

    assert_equal 2, @user.expenses.count
    assert_equal %i[create mark_paid], @mercury.names
    assert_equal "Merchant t2", @mercury.calls.first.last[:merchant_name]
  end

  test "a previously skipped expense is uploaded once its report is reimbursed" do
    run_import([ expensify_row("t1", expensify_report_status: "Approved", reimbursed_externally: false) ])
    assert @user.expenses.find_by!(expensify_transaction_id: "t1").skipped?

    run_import([ expensify_row("t1") ])
    assert @user.expenses.find_by!(expensify_transaction_id: "t1").synced?
    assert_equal %i[create mark_paid], @mercury.names
  end

  test "cancels the reimbursement when it can't be marked paid" do
    @mercury.fail_mark_paid = true
    run_import([ expensify_row("t1") ])

    expense = @user.expenses.find_by!(expensify_transaction_id: "t1")
    assert expense.failed?
    assert_nil expense.mercury_reimbursement_id, "cancelled reimbursement is forgotten so it is recreated next run"
    assert_nil expense.mercury_idempotency_key
    assert_match(/cancelled so it can't be paid out/, expense.status_message)
    assert_equal %i[create mark_paid cancel], @mercury.names
    assert_equal 1, @log.reload.expenses_failed
  end

  test "flags for action when a reimbursement can be neither marked paid nor cancelled, then retries marking it" do
    @mercury.fail_mark_paid = true
    @mercury.fail_cancel = true
    run_import([ expensify_row("t1") ])

    expense = @user.expenses.find_by!(expensify_transaction_id: "t1")
    assert expense.failed?
    assert_equal "reimb-1", expense.mercury_reimbursement_id
    assert_match(/ACTION NEEDED/, expense.status_message)
    assert_includes @user.expenses.awaiting_mark_paid, expense

    @mercury.fail_mark_paid = false
    @mercury.calls.clear
    SyncService.new(@user, @user.sync_logs.create!(kind: "upload_pending"), mercury: @mercury).upload_pending

    assert expense.reload.synced?
    assert_equal %i[mark_paid], @mercury.names, "must not create a second reimbursement"
  end

  test "records create failures and retries them with the same idempotency key" do
    @mercury.fail_create = true
    run_import([ expensify_row("t1") ])

    expense = @user.expenses.find_by!(expensify_transaction_id: "t1")
    assert expense.failed?
    first_key = @mercury.calls.first.last[:idempotency_key]

    @mercury.fail_create = false
    @mercury.calls.clear
    SyncService.new(@user, @user.sync_logs.create!(kind: "upload_pending"), mercury: @mercury).upload_pending

    assert expense.reload.synced?
    assert_equal first_key, @mercury.calls.first.last[:idempotency_key]
  end

  test "fails the sync when Expensify fails" do
    SyncService.new(@user, @log, expensify: FakeExpensify.new([], error: "Expensify API error 407: bad creds"), mercury: @mercury).run_expensify_import

    assert @log.reload.failed?
    assert_match(/bad creds/, @log.error_message)
    assert_empty @mercury.calls
  end

  test "uses the configured history start date" do
    @user.update!(expensify_history_start_date: Date.new(2019, 1, 1))
    run_import([])
    assert_equal Date.new(2019, 1, 1), @expensify.requested_start
  end

  test "upload_pending uploads CSV-imported expenses" do
    @user.expenses.create!(merchant: "Office Depot", amount_cents: 2500, expense_date: Date.new(2022, 1, 5),
                           currency: "USD", reimbursed_externally: true)
    log = @user.sync_logs.create!(kind: "upload_pending")
    SyncService.new(@user, log, mercury: @mercury).upload_pending

    assert log.reload.completed?
    assert_equal 1, log.expenses_synced
    assert_equal %i[create mark_paid], @mercury.names
    assert_match(/Historical expense/, @mercury.calls.last.last)
  end
end
