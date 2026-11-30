require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  test "GET /login renders login form" do
    get login_path
    assert_response :success
  end

  test "GET /login redirects to dashboard when already logged in" do
    sign_in(users(:alice))
    get login_path
    assert_redirected_to dashboard_path
  end

  test "POST /login with valid credentials logs in user" do
    post login_path, params: { email: "alice@example.com", password: "password123" }
    assert_redirected_to dashboard_path
    assert_equal users(:alice).id, session[:user_id]
  end

  test "POST /login is case-insensitive for email" do
    post login_path, params: { email: "ALICE@EXAMPLE.COM", password: "password123" }
    assert_redirected_to dashboard_path
  end

  test "POST /login with invalid password renders login" do
    post login_path, params: { email: "alice@example.com", password: "wrongpassword" }
    assert_response :unprocessable_entity
    assert_nil session[:user_id]
  end

  test "POST /login with unknown email renders login" do
    post login_path, params: { email: "nobody@example.com", password: "password123" }
    assert_response :unprocessable_entity
    assert_nil session[:user_id]
  end

  test "DELETE /logout logs out user" do
    sign_in(users(:alice))
    delete logout_path
    assert_redirected_to login_path
    assert_nil session[:user_id]
  end
end
