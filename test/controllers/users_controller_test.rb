require "test_helper"

class UsersControllerTest < ActionDispatch::IntegrationTest
  setup { ENV["ALLOW_SIGNUPS"] = "true" }
  teardown { ENV.delete("ALLOW_SIGNUPS") }

  test "signup is closed once an account exists unless ALLOW_SIGNUPS is set" do
    ENV.delete("ALLOW_SIGNUPS")
    get signup_path
    assert_redirected_to login_path
    assert_no_difference("User.count") do
      post signup_path, params: { user: { email: "x@example.com", password: "password123", password_confirmation: "password123" } }
    end
  end

  test "first account can sign up even without ALLOW_SIGNUPS" do
    ENV.delete("ALLOW_SIGNUPS")
    SyncLog.delete_all
    Expense.delete_all
    User.delete_all
    get signup_path
    assert_response :success
  end
  test "GET /signup renders signup form" do
    get signup_path
    assert_response :success
  end

  test "GET /signup redirects to dashboard when logged in" do
    sign_in(users(:alice))
    get signup_path
    assert_redirected_to dashboard_path
  end

  test "POST /signup creates user and logs in" do
    assert_difference("User.count", 1) do
      post signup_path, params: {
        user: {
          email: "newuser@example.com",
          password: "password123",
          password_confirmation: "password123"
        }
      }
    end
    assert_redirected_to edit_user_path(User.find_by(email: "newuser@example.com"))
    assert_not_nil session[:user_id]
  end

  test "POST /signup with invalid data renders form" do
    assert_no_difference("User.count") do
      post signup_path, params: {
        user: {
          email: "not-an-email",
          password: "short",
          password_confirmation: "short"
        }
      }
    end
    assert_response :unprocessable_entity
  end

  test "POST /signup with duplicate email renders form" do
    assert_no_difference("User.count") do
      post signup_path, params: {
        user: {
          email: "alice@example.com",
          password: "password123",
          password_confirmation: "password123"
        }
      }
    end
    assert_response :unprocessable_entity
  end

  test "GET /users/:id/edit requires login" do
    get edit_user_path(users(:alice))
    assert_redirected_to login_path
  end

  test "GET /users/:id/edit renders settings form" do
    sign_in(users(:alice))
    get edit_user_path(users(:alice))
    assert_response :success
  end

  test "PATCH /users/:id updates user settings" do
    sign_in(users(:alice))
    patch user_path(users(:alice)), params: {
      user: {
        email: "alice_updated@example.com",
        expensify_partner_user_id: "new_partner_id",
        expensify_partner_user_secret: "new_secret",
        mercury_api_token: "new_token",
        mercury_sandbox: "1",
        import_unreimbursed: "1",
        expensify_history_start_date: "2019-06-01"
      }
    }
    assert_redirected_to edit_user_path(users(:alice))
    users(:alice).reload
    assert_equal "alice_updated@example.com", users(:alice).email
    assert_equal "new_partner_id", users(:alice).expensify_partner_user_id
    assert_equal "new_token", users(:alice).mercury_api_token
    assert users(:alice).mercury_sandbox?
    assert users(:alice).import_unreimbursed?
    assert_equal Date.new(2019, 6, 1), users(:alice).expensify_history_start_date
  end

  test "PATCH /users/:id with blank secrets keeps the stored secrets" do
    sign_in(users(:alice))
    patch user_path(users(:alice)), params: {
      user: { expensify_partner_user_secret: "", mercury_api_token: "", password: "" }
    }
    assert_redirected_to edit_user_path(users(:alice))
    users(:alice).reload
    assert_equal "secret_alice", users(:alice).expensify_partner_user_secret
    assert_equal "secret-token:mercury_token_alice", users(:alice).mercury_api_token
  end

  test "credentials are encrypted at rest" do
    raw = User.connection.select_value("SELECT mercury_api_token FROM users WHERE id = #{users(:alice).id}")
    assert_not_includes raw, "mercury_token_alice"
    assert_equal "secret-token:mercury_token_alice", users(:alice).reload.mercury_api_token
  end

  test "settings page does not render stored secrets" do
    sign_in(users(:alice))
    get edit_user_path(users(:alice))
    assert_response :success
    assert_not_includes response.body, "secret_alice"
    assert_not_includes response.body, "mercury_token_alice"
  end

  test "PATCH /users/:id with invalid data renders edit" do
    sign_in(users(:alice))
    patch user_path(users(:alice)), params: {
      user: { email: "not-valid-email" }
    }
    assert_response :unprocessable_entity
  end
end
