class DashboardController < ApplicationController
  def index
    @recent_expenses   = current_user.expenses.recent_first.limit(5)
    @pending_count     = current_user.expenses.where(status: [ :pending, :failed, :skipped ]).count
    @synced_count      = current_user.expenses.synced.count
    @total_count       = current_user.expenses.count
    @recent_sync_logs  = current_user.sync_logs.order(created_at: :desc).limit(5)
    @last_sync         = current_user.sync_logs.completed.order(completed_at: :desc).first
    @active_sync       = current_user.sync_logs.active.order(created_at: :desc).first
    @needs_attention   = current_user.expenses.awaiting_mark_paid.where(status: :failed).count
  end
end
