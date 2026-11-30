require "test_helper"

class ExpensesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in(users(:alice))
  end

  test "GET /expenses redirects to login when not authenticated" do
    delete logout_path
    get expenses_path
    assert_redirected_to login_path
  end

  test "GET /expenses lists expenses" do
    get expenses_path
    assert_response :success
  end

  test "GET /expenses filters by status" do
    get expenses_path(status: "pending")
    assert_response :success
    # Only pending expenses for alice: coffee fixture
    assert_match /Starbucks/, response.body
  end

  test "GET /expenses/:id shows expense" do
    get expense_path(expenses(:coffee))
    assert_response :success
  end

  test "GET /expenses/:id returns 302 for another user's expense" do
    other_expense = expenses(:coffee)
    sign_in(users(:bob))
    get expense_path(other_expense)
    assert_redirected_to expenses_path
  end

  test "GET /expenses/new renders new expense form" do
    get new_expense_path
    assert_response :success
  end

  test "POST /expenses creates expense" do
    assert_difference("Expense.count", 1) do
      post expenses_path, params: {
        expense: {
          merchant: "New Merchant",
          amount: "25.50",
          currency: "USD",
          expense_date: Date.today.to_s,
          category: "Meals",
          description: "Business lunch"
        }
      }
    end
    assert_redirected_to expenses_path
  end

  test "POST /expenses with invalid data renders form" do
    assert_no_difference("Expense.count") do
      post expenses_path, params: {
        expense: {
          merchant: "",
          amount: "",
          expense_date: Date.today.to_s,
          currency: "USD"
        }
      }
    end
    assert_response :unprocessable_entity
  end

  test "DELETE /expenses/:id destroys expense" do
    expense = expenses(:coffee)
    assert_difference("Expense.count", -1) do
      delete expense_path(expense)
    end
    assert_redirected_to expenses_path
  end

  test "DELETE /expenses/:id cannot delete another user's expense" do
    expense = expenses(:coffee)
    sign_in(users(:bob))
    assert_no_difference("Expense.count") do
      delete expense_path(expense)
    end
    assert_redirected_to expenses_path
  end

  test "GET /expenses/import_csv renders upload form" do
    get import_csv_expenses_path
    assert_response :success
  end

  test "POST /expenses/import_csv without file shows error" do
    post import_csv_expenses_path
    assert_response :unprocessable_entity
  end

  test "POST /expenses/import_csv with valid CSV imports expenses" do
    csv_content = <<~CSV
      Merchant,Amount,Date,Currency,Category,Description
      Coffee Shop,5.50,2024-01-15,USD,Meals,Morning coffee
      Taxi,12.00,2024-01-16,USD,Travel,Airport ride
    CSV

    csv_file = Rack::Test::UploadedFile.new(
      StringIO.new(csv_content),
      "text/csv",
      original_filename: "expenses.csv"
    )

    assert_difference("Expense.count", 2) do
      post import_csv_expenses_path, params: { csv_file: csv_file }
    end
    assert_redirected_to expenses_path
    assert_match(/imported/, flash[:notice])
  end

  test "POST /expenses/import_csv with invalid CSV shows error" do
    csv_file = Rack::Test::UploadedFile.new(
      StringIO.new("not,valid,csv\nwithout,required,headers"),
      "text/csv",
      original_filename: "bad.csv"
    )

    assert_no_difference("Expense.count") do
      post import_csv_expenses_path, params: { csv_file: csv_file }
    end
    assert_response :unprocessable_entity
  end

  test "POST /expenses/import_csv deduplicates by transaction_id" do
    csv_content = <<~CSV
      TransactionID,Merchant,Amount,Date,Currency
      exp-txn-001,United Airlines,450.00,2024-01-14,USD
      exp-txn-999,New Merchant,20.00,2024-01-16,USD
    CSV

    csv_file = Rack::Test::UploadedFile.new(
      StringIO.new(csv_content),
      "text/csv",
      original_filename: "expenses.csv"
    )

    # exp-txn-001 already exists (fixture: flight)
    assert_difference("Expense.count", 1) do
      post import_csv_expenses_path, params: { csv_file: csv_file }
    end
    assert_match(/1 expenses added, 1 skipped/, flash[:notice])
  end
end
