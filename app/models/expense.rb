class Expense < ApplicationRecord
  belongs_to :user

  enum :status, {
    pending: 0,
    synced: 1,
    failed: 2,
    skipped: 3
  }

  validates :merchant, presence: true
  validates :amount_cents, presence: true, numericality: { only_integer: true }
  validates :expense_date, presence: true
  validates :currency, presence: true

  scope :unsynced, -> { where(status: [ :pending, :failed ]) }
  scope :by_date, -> { order(expense_date: :asc) }
  scope :recent_first, -> { order(expense_date: :desc) }

  def amount
    amount_cents.to_f / 100.0
  end

  def amount=(dollars)
    self.amount_cents = (dollars.to_f * 100).round
  end

  def synced?
    status == "synced"
  end

  def from_expensify?
    expensify_transaction_id.present?
  end

  def receipt_attached?
    receipt_url.present?
  end
end
