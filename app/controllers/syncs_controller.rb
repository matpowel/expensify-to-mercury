class SyncsController < ApplicationController
  def index
    @sync_logs = current_user.sync_logs.order(created_at: :desc)
  end

  def show
    @sync_log = current_user.sync_logs.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    redirect_to syncs_path, alert: "Sync log not found."
  end

  # POST /syncs/from_expensify — export the full Expensify history and upload it to Mercury
  def from_expensify
    unless current_user.expensify_configured?
      return redirect_to edit_user_path(current_user), alert: "Please configure your Expensify credentials first."
    end

    enqueue_sync("expensify")
  end

  # POST /syncs/upload_pending — upload imported (CSV/manual/failed) expenses to Mercury
  def upload_pending
    unless current_user.expenses.where(status: [ :pending, :failed, :skipped ]).exists?
      return redirect_to expenses_path, notice: "No pending expenses to sync."
    end

    enqueue_sync("upload_pending")
  end

  private

  def enqueue_sync(kind)
    unless current_user.mercury_configured?
      return redirect_to edit_user_path(current_user), alert: "Please configure your Mercury API token first."
    end

    if (active = current_user.sync_logs.active.order(:created_at).last)
      return redirect_to sync_path(active), alert: "A sync is already in progress."
    end

    sync_log = current_user.sync_logs.create!(kind: kind, status: :queued)
    SyncJob.perform_later(sync_log)
    redirect_to sync_path(sync_log), notice: "Sync started. This page updates automatically."
  end
end
