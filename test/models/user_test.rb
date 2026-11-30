require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "valid user with all required fields" do
    user = User.new(email: "test@example.com", password: "password123", password_confirmation: "password123")
    assert user.valid?
  end

  test "invalid without email" do
    user = User.new(password: "password123")
    assert_not user.valid?
    assert_includes user.errors[:email], "can't be blank"
  end

  test "invalid with duplicate email" do
    existing = users(:alice)
    user = User.new(email: existing.email, password: "password123")
    assert_not user.valid?
    assert_includes user.errors[:email], "has already been taken"
  end

  test "email is case-insensitively unique" do
    existing = users(:alice)
    user = User.new(email: existing.email.upcase, password: "password123")
    assert_not user.valid?
  end

  test "invalid with malformed email" do
    user = User.new(email: "not-an-email", password: "password123")
    assert_not user.valid?
    assert_includes user.errors[:email], "is invalid"
  end

  test "invalid with short password" do
    user = User.new(email: "new@example.com", password: "short")
    assert_not user.valid?
    assert_includes user.errors[:password], "is too short (minimum is 8 characters)"
  end

  test "saves email in lowercase" do
    user = User.create!(email: "UPPER@EXAMPLE.COM", password: "password123")
    assert_equal "upper@example.com", user.email
  end

  test "authenticates with correct password" do
    user = users(:alice)
    assert user.authenticate("password123")
  end

  test "does not authenticate with wrong password" do
    user = users(:alice)
    assert_not user.authenticate("wrongpassword")
  end

  test "expensify_configured? returns true when credentials present" do
    assert users(:alice).expensify_configured?
  end

  test "expensify_configured? returns false when credentials missing" do
    assert_not users(:bob).expensify_configured?
  end

  test "mercury_configured? returns true when credentials present" do
    assert users(:alice).mercury_configured?
  end

  test "mercury_configured? returns false when credentials missing" do
    assert_not users(:bob).mercury_configured?
  end

  test "fully_configured? requires both expensify and mercury credentials" do
    assert users(:alice).fully_configured?
    assert_not users(:bob).fully_configured?
  end

  test "has many expenses" do
    assert_equal 3, users(:alice).expenses.count
  end

  test "has many sync_logs" do
    assert_equal 3, users(:alice).sync_logs.count
  end

  test "destroying user destroys associated expenses" do
    alice = users(:alice)
    expense_ids = alice.expenses.pluck(:id)
    alice.destroy
    expense_ids.each do |id|
      assert_nil Expense.find_by(id: id)
    end
  end
end
