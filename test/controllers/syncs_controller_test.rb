require "test_helper"

class SyncsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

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
    assert_match(/Mercury API token/, flash[:alert])
  end

  test "POST /syncs/from_expensify queues a background sync and redirects" do
    assert_difference("SyncLog.count", 1) do
      assert_enqueued_with(job: SyncJob) do
        post from_expensify_syncs_path
      end
    end

    new_log = SyncLog.order(:created_at).last
    assert_redirected_to sync_path(new_log)
    assert new_log.queued?
    assert_equal "expensify", new_log.kind
  end

  test "POST /syncs/from_expensify refuses to start while another sync is active" do
    active = users(:alice).sync_logs.create!(status: :running, kind: "expensify")
    assert_no_difference("SyncLog.count") do
      post from_expensify_syncs_path
    end
    assert_redirected_to sync_path(active)
    assert_no_enqueued_jobs
  end

  test "GET /syncs/:id auto-refreshes while a sync is active" do
    active = users(:alice).sync_logs.create!(status: :running, kind: "expensify", progress_message: "Exporting…")
    get sync_path(active)
    assert_response :success
    assert_match(/http-equiv="refresh"/, response.body)
    assert_match(/Exporting…/, response.body)
  end

  test "POST /syncs/upload_pending redirects when mercury not configured" do
    users(:alice).update!(mercury_api_token: nil)
    post upload_pending_syncs_path
    assert_redirected_to edit_user_path(users(:alice))
  end

  test "POST /syncs/upload_pending redirects when no pending expenses" do
    # Mark all expenses as synced
    users(:alice).expenses.update_all(status: :synced)
    post upload_pending_syncs_path
    assert_redirected_to expenses_path
    assert_match(/No pending expenses/, flash[:notice])
  end

  test "POST /syncs/upload_pending creates sync log when pending expenses exist" do
    assert users(:alice).expenses.unsynced.any?

    assert_difference("SyncLog.count", 1) do
      assert_enqueued_with(job: SyncJob) do
        post upload_pending_syncs_path
      end
    end

    new_log = SyncLog.order(:created_at).last
    assert_redirected_to sync_path(new_log)
    assert_equal "upload_pending", new_log.kind
  end
end
