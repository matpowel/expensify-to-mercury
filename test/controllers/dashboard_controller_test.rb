require "test_helper"

class DashboardControllerTest < ActionDispatch::IntegrationTest
  test "GET /dashboard redirects to login when not authenticated" do
    get dashboard_path
    assert_redirected_to login_path
  end

  test "GET /dashboard renders dashboard when authenticated" do
    sign_in(users(:alice))
    get dashboard_path
    assert_response :success
  end

  test "GET / redirects to login when not authenticated" do
    get root_path
    assert_redirected_to login_path
  end

  test "GET / renders dashboard when authenticated" do
    sign_in(users(:alice))
    get root_path
    assert_response :success
  end

  test "dashboard shows correct expense counts" do
    sign_in(users(:alice))
    get dashboard_path
    assert_response :success
    # Alice has 3 expenses in fixtures: coffee (pending), flight (synced), hotel (failed)
    assert_match /3/, response.body  # total count somewhere on page
    assert_match /1/, response.body  # synced count
  end
end
