require "test_helper"

class ExpenseTest < ActiveSupport::TestCase
  def valid_attrs
    {
      user: users(:alice),
      merchant: "Coffee Shop",
      amount_cents: 500,
      currency: "USD",
      expense_date: Date.today
    }
  end

  test "valid expense with required fields" do
    expense = Expense.new(valid_attrs)
    assert expense.valid?
  end

  test "invalid without merchant" do
    expense = Expense.new(valid_attrs.merge(merchant: nil))
    assert_not expense.valid?
    assert_includes expense.errors[:merchant], "can't be blank"
  end

  test "invalid without amount_cents" do
    expense = Expense.new(valid_attrs.merge(amount_cents: nil))
    assert_not expense.valid?
    assert_includes expense.errors[:amount_cents], "can't be blank"
  end

  test "invalid without expense_date" do
    expense = Expense.new(valid_attrs.merge(expense_date: nil))
    assert_not expense.valid?
    assert_includes expense.errors[:expense_date], "can't be blank"
  end

  test "invalid without currency" do
    expense = Expense.new(valid_attrs.merge(currency: nil))
    assert_not expense.valid?
    assert_includes expense.errors[:currency], "can't be blank"
  end

  test "amount returns dollars from cents" do
    expense = expenses(:coffee)
    assert_equal 7.50, expense.amount
  end

  test "amount= sets amount_cents from dollars" do
    expense = Expense.new(valid_attrs)
    expense.amount = 12.99
    assert_equal 1299, expense.amount_cents
  end

  test "amount= rounds correctly" do
    expense = Expense.new(valid_attrs)
    expense.amount = 0.005
    assert_equal 1, expense.amount_cents
  end

  test "synced? returns true for synced status" do
    assert expenses(:flight).synced?
    assert_not expenses(:coffee).synced?
  end

  test "from_expensify? returns true when expensify_transaction_id present" do
    assert expenses(:flight).from_expensify?
    assert_not expenses(:coffee).from_expensify?
  end

  test "receipt_attached? returns true when receipt_url present" do
    expense = Expense.new(valid_attrs.merge(receipt_url: "https://example.com/receipt.pdf"))
    assert expense.receipt_attached?
    assert_not Expense.new(valid_attrs).receipt_attached?
  end

  test "unsynced scope returns pending and failed" do
    alice = users(:alice)
    unsynced = alice.expenses.unsynced
    assert_includes unsynced, expenses(:coffee)  # pending
    assert_includes unsynced, expenses(:hotel)   # failed
    assert_not_includes unsynced, expenses(:flight) # synced
  end

  test "synced scope returns only synced" do
    alice = users(:alice)
    synced = alice.expenses.synced
    assert_includes synced, expenses(:flight)
    assert_not_includes synced, expenses(:coffee)
  end

  test "recent_first scope orders by expense_date desc" do
    alice = users(:alice)
    dates = alice.expenses.recent_first.map(&:expense_date)
    assert_equal dates.sort.reverse, dates
  end

  test "default status is pending" do
    expense = Expense.create!(valid_attrs)
    assert expense.pending?
  end

  test "prevents duplicate expensify_transaction_id per user" do
    expenses(:flight).dup.tap do |e|
      e.expensify_transaction_id = "exp-txn-001"
      e.user = users(:alice)
      assert_raises(ActiveRecord::RecordNotUnique) { e.save! }
    end
  end

  test "enum statuses" do
    expense = expenses(:coffee)
    assert expense.pending?
    expense.synced!
    assert expense.synced?
    expense.failed!
    assert expense.failed?
    expense.skipped!
    assert expense.skipped?
  end
end
