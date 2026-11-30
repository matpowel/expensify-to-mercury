# Runs a migration in the background (Solid Queue). Only one sync per user
# runs at a time.
class SyncJob < ApplicationJob
  queue_as :default

  limits_concurrency to: 1, key: ->(sync_log) { "sync-user-#{sync_log.user_id}" }, duration: SyncLog::STALE_AFTER

  discard_on ActiveJob::DeserializationError

  def perform(sync_log)
    service = SyncService.new(sync_log.user, sync_log)
    case sync_log.kind
    when "expensify" then service.run_expensify_import
    when "upload_pending" then service.upload_pending
    end
  end
end
