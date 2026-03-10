require "test_helper"

class SyncsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in(users(:alice))
  end

  test "GET /syncs redirects to login when not authenticated" do
    delete logout_path
    get syncs_path
    assert_redirected_to login_path
  end

  test "GET /syncs lists sync logs" do
    get syncs_path
    assert_response :success
    assert_match /Sync History/, response.body
  end

  test "GET /syncs/:id shows sync log" do
    get sync_path(sync_logs(:completed_sync))
    assert_response :success
  end

  test "GET /syncs/:id redirects for unknown id" do
    get sync_path(id: 999999)
    assert_redirected_to syncs_path
  end

  test "POST /syncs/from_expensify redirects to settings when expensify not configured" do
    sign_in(users(:bob))
    post from_expensify_syncs_path
    assert_redirected_to edit_user_path(users(:bob))
    assert_match(/Expensify credentials/, flash[:alert])
  end

  test "POST /syncs/from_expensify redirects to settings when mercury not configured" do
    users(:alice).update!(mercury_api_token: nil)
    post from_expensify_syncs_path
    assert_redirected_to edit_user_path(users(:alice))
    assert_match(/Mercury Bank credentials/, flash[:alert])
  end

  test "POST /syncs/from_expensify creates a sync log and redirects" do
    assert_difference("SyncLog.count", 1) do
      post from_expensify_syncs_path
    end

    new_log = SyncLog.order(:created_at).last
    assert_redirected_to sync_path(new_log)
    # Sync will fail (no real API in tests) but a log should be created
    assert_includes [ "completed", "failed" ], new_log.status
  end

  test "POST /syncs/upload_pending redirects when mercury not configured" do
    sign_in(users(:bob))
    post upload_pending_syncs_path
    assert_redirected_to edit_user_path(users(:bob))
  end

  test "POST /syncs/upload_pending redirects when no pending expenses" do
    # Mark all expenses as synced
    users(:alice).expenses.update_all(status: :synced)
    post upload_pending_syncs_path
    assert_redirected_to expenses_path
    assert_match(/No pending expenses/, flash[:notice])
  end

  test "POST /syncs/upload_pending creates sync log when pending expenses exist" do
    # Ensure there are pending expenses
    assert users(:alice).expenses.unsynced.any?

    assert_difference("SyncLog.count", 1) do
      post upload_pending_syncs_path
    end

    new_log = SyncLog.order(:created_at).last
    assert_redirected_to sync_path(new_log)
    # Sync will fail (no real Mercury API in tests) but a log should be created
    assert_includes [ "completed", "failed" ], new_log.status
  end
end
