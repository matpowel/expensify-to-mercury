class SyncLog < ApplicationRecord
  KINDS = %w[expensify upload_pending].freeze
  # A run that has been "running" this long without finishing is assumed dead
  # (e.g. the instance restarted mid-job) and no longer blocks new runs.
  STALE_AFTER = 6.hours

  belongs_to :user

  enum :status, {
    queued: 3,
    running: 0,
    completed: 1,
    failed: 2
  }

  validates :status, presence: true
  validates :kind, inclusion: { in: KINDS }

  scope :active, -> { where(status: [ :queued, :running ]).where("sync_logs.created_at > ?", STALE_AFTER.ago) }

  def kind_label
    kind == "expensify" ? "Expensify → Mercury" : "Upload pending"
  end

  def active?
    queued? || running?
  end

  def duration
    return nil unless started_at && completed_at
    completed_at - started_at
  end

  def duration_human
    return nil unless duration
    secs = duration.to_i
    return "#{secs}s" if secs < 60
    "#{secs / 60}m #{secs % 60}s"
  end
end
