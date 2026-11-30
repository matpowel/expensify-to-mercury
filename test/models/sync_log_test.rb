require "test_helper"

class SyncLogTest < ActiveSupport::TestCase
  test "valid sync_log" do
    log = SyncLog.new(user: users(:alice), status: :running)
    assert log.valid?
  end

  test "invalid without user" do
    log = SyncLog.new(status: :running)
    assert_not log.valid?
  end

  test "invalid without status" do
    log = SyncLog.new(user: users(:alice), status: nil)
    assert_not log.valid?
  end

  test "duration returns nil when started_at or completed_at is missing" do
    log = sync_logs(:stale_running_sync)
    assert_nil log.duration
  end

  test "duration returns seconds between start and completion" do
    log = sync_logs(:completed_sync)
    expected = log.completed_at - log.started_at
    assert_equal expected, log.duration
  end

  test "duration_human returns seconds for short durations" do
    log = SyncLog.new(
      user: users(:alice),
      status: :completed,
      started_at: Time.current - 45.seconds,
      completed_at: Time.current
    )
    assert_equal "45s", log.duration_human
  end

  test "duration_human returns minutes for longer durations" do
    log = SyncLog.new(
      user: users(:alice),
      status: :completed,
      started_at: Time.current - 125.seconds,
      completed_at: Time.current
    )
    assert_equal "2m 5s", log.duration_human
  end

  test "duration_human returns nil when duration is nil" do
    log = sync_logs(:stale_running_sync)
    assert_nil log.duration_human
  end

  test "enum statuses" do
    log = sync_logs(:completed_sync)
    assert log.completed?

    log = sync_logs(:stale_running_sync)
    assert log.running?

    log = sync_logs(:failed_sync)
    assert log.failed?
  end

  test "invalid with unknown kind" do
    log = SyncLog.new(user: users(:alice), status: :queued, kind: "bogus")
    assert_not log.valid?
  end

  test "active scope ignores stale running syncs" do
    assert_not SyncLog.active.exists?(sync_logs(:stale_running_sync).id)
    fresh = SyncLog.create!(user: users(:alice), status: :running)
    assert SyncLog.active.exists?(fresh.id)
    assert users(:alice).sync_in_progress?
  end

  test "belongs to user" do
    assert_equal users(:alice), sync_logs(:completed_sync).user
  end
end
