require "test_helper"

class UsersControllerTest < ActionDispatch::IntegrationTest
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
    assert_redirected_to dashboard_path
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
        mercury_account_id: "new_account"
      }
    }
    assert_redirected_to edit_user_path(users(:alice))
    users(:alice).reload
    assert_equal "alice_updated@example.com", users(:alice).email
    assert_equal "new_partner_id", users(:alice).expensify_partner_user_id
  end

  test "PATCH /users/:id with invalid data renders edit" do
    sign_in(users(:alice))
    patch user_path(users(:alice)), params: {
      user: { email: "not-valid-email" }
    }
    assert_response :unprocessable_entity
  end
end
