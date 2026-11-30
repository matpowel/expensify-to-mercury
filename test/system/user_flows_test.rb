require "application_system_test_case"

class UserFlowsTest < ApplicationSystemTestCase
  setup { ENV["ALLOW_SIGNUPS"] = "true" }
  teardown { ENV.delete("ALLOW_SIGNUPS") }

  test "user can sign up, log in, and see dashboard" do
    visit signup_path

    fill_in "Email", with: "systemtest@example.com"
    fill_in "Password", with: "password123"
    fill_in "Confirm Password", with: "password123"
    click_button "Create Account"

    assert_current_path edit_user_path(User.find_by!(email: "systemtest@example.com"))
    assert_text "Account Settings"

    click_link "Dashboard"
    assert_current_path dashboard_path
    assert_text "Setup Required"
  end

  test "user sees error for invalid signup" do
    visit signup_path

    fill_in "Email", with: "not-an-email"
    fill_in "Password", with: "short"
    fill_in "Confirm Password", with: "short"
    click_button "Create Account"

    assert_text "is invalid"
  end

  test "user can log in with valid credentials" do
    visit login_path

    fill_in "Email", with: "alice@example.com"
    fill_in "Password", with: "password123"
    click_button "Sign In"

    assert_current_path dashboard_path
    assert_text "Dashboard"
  end

  test "user sees error for invalid login" do
    visit login_path

    fill_in "Email", with: "alice@example.com"
    fill_in "Password", with: "wrongpassword"
    click_button "Sign In"

    assert_text "Invalid email or password"
  end

  test "user can log out" do
    visit login_path
    fill_in "Email", with: "alice@example.com"
    fill_in "Password", with: "password123"
    click_button "Sign In"

    click_button "Sign Out"
    assert_current_path login_path
  end

  test "unauthenticated user is redirected to login" do
    visit expenses_path
    assert_current_path login_path
    assert_text "Please sign in"
  end

  test "user can navigate to expenses page" do
    visit login_path
    fill_in "Email", with: "alice@example.com"
    fill_in "Password", with: "password123"
    click_button "Sign In"

    click_link "Expenses"
    assert_current_path expenses_path
    assert_text "Expenses"
  end

  test "user can navigate to settings and see credential status" do
    visit login_path
    fill_in "Email", with: "alice@example.com"
    fill_in "Password", with: "password123"
    click_button "Sign In"

    click_link "Settings"
    assert_text "Account Settings"
    assert_text "Expensify Credentials"
    assert_text "Mercury Bank Credentials"
  end

  test "user can view CSV import form" do
    visit login_path
    fill_in "Email", with: "alice@example.com"
    fill_in "Password", with: "password123"
    click_button "Sign In"

    visit import_csv_expenses_path
    assert_text "Import Expenses from CSV"
    assert_text "CSV Format"
  end

  test "user can add expense manually" do
    visit login_path
    fill_in "Email", with: "alice@example.com"
    fill_in "Password", with: "password123"
    click_button "Sign In"

    visit new_expense_path
    fill_in "Merchant", with: "Test Vendor"
    fill_in "Amount", with: "42.50"
    fill_in "Date", with: Date.today.strftime("%Y-%m-%d")
    select "USD", from: "Currency"
    click_button "Add Expense"

    assert_current_path expenses_path
    assert_text "Expense added successfully"
  end

  test "user can view sync history" do
    visit login_path
    fill_in "Email", with: "alice@example.com"
    fill_in "Password", with: "password123"
    click_button "Sign In"

    click_link "Syncs"
    assert_text "Sync History"
  end
end
