class SyncLog < ApplicationRecord
  belongs_to :user

  enum :status, {
    running: 0,
    completed: 1,
    failed: 2
  }

  validates :status, presence: true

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
