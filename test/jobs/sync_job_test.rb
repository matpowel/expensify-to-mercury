require "test_helper"

class SyncJobTest < ActiveJob::TestCase
  test "runs the upload for upload_pending syncs" do
    user = users(:alice)
    user.expenses.delete_all
    log = user.sync_logs.create!(kind: "upload_pending")

    SyncJob.perform_now(log)

    assert log.reload.completed?
    assert_equal 0, log.expenses_total
  end

  test "runs the full Expensify import for expensify syncs" do
    user = users(:bob) # no Expensify credentials, so the export step fails fast
    log = user.sync_logs.create!(kind: "expensify")

    SyncJob.perform_now(log)

    assert log.reload.failed?
    assert_match(/Expensify credentials not configured/, log.error_message)
  end
end
