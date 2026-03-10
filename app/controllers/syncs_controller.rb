class SyncsController < ApplicationController
  def index
    @sync_logs = current_user.sync_logs.order(created_at: :desc)
  end

  def show
    @sync_log = current_user.sync_logs.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    redirect_to syncs_path, alert: "Sync log not found."
  end

  # POST /syncs/from_expensify — fetch expenses from Expensify and upload to Mercury
  def from_expensify
    unless current_user.expensify_configured?
      return redirect_to edit_user_path(current_user),
        alert: "Please configure your Expensify credentials first."
    end

    unless current_user.mercury_configured?
      return redirect_to edit_user_path(current_user),
        alert: "Please configure your Mercury Bank credentials first."
    end

    sync_log = current_user.sync_logs.create!(status: :running, started_at: Time.current)

    # Run synchronously for simplicity (can be moved to a background job)
    SyncService.new(current_user, sync_log).run

    redirect_to sync_path(sync_log), notice: "Expensify sync completed."
  end

  # POST /syncs/upload_pending — upload all pending (CSV-imported) expenses to Mercury
  def upload_pending
    unless current_user.mercury_configured?
      return redirect_to edit_user_path(current_user),
        alert: "Please configure your Mercury Bank credentials first."
    end

    pending = current_user.expenses.unsynced.to_a

    if pending.empty?
      return redirect_to expenses_path, notice: "No pending expenses to sync."
    end

    sync_log = current_user.sync_logs.create!(
      status: :running,
      started_at: Time.current,
      expenses_total: pending.count
    )

    SyncService.new(current_user, sync_log).upload_pending(pending)

    redirect_to sync_path(sync_log), notice: "Mercury upload completed."
  end
end
