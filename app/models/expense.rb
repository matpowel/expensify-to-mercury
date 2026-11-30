class Expense < ApplicationRecord
  # Expensify report statuses (as exported by report.status) that mean the
  # report is finished and its expenses were already paid back outside Mercury.
  SETTLED_REPORT_STATUSES = %w[Reimbursed Closed].freeze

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
  validates :currency, presence: true, format: { with: /\A[A-Z]{3}\z/, message: "must be a 3-letter ISO code" }

  normalizes :currency, with: ->(value) { value.to_s.strip.upcase }

  scope :unsynced, -> { where(status: [ :pending, :failed ]) }
  scope :by_date, -> { order(expense_date: :asc, id: :asc) }
  scope :recent_first, -> { order(expense_date: :desc, id: :desc) }
  # Created in Mercury but not yet marked as paid — these could be paid out by Mercury.
  scope :awaiting_mark_paid, -> { where.not(mercury_reimbursement_id: nil).where(mercury_marked_paid_at: nil, reimbursed_externally: true) }

  def self.settled_report_status?(report_status)
    SETTLED_REPORT_STATUSES.include?(report_status.to_s.strip)
  end

  def amount
    amount_cents.to_d / 100 if amount_cents
  end

  def amount=(dollars)
    self.amount_cents = dollars.blank? ? nil : (BigDecimal(dollars.to_s.delete(",$ ")) * 100).round
  rescue ArgumentError
    self.amount_cents = nil
  end

  def from_expensify?
    expensify_transaction_id.present?
  end

  def receipt_attached?
    receipt_url.present?
  end

  def in_mercury?
    mercury_reimbursement_id.present?
  end

  # Whether this expense should be uploaded to Mercury for the given user, and if
  # not, why. Returns nil when eligible, or a human-readable skip reason.
  def ineligibility_reason(for_user: user)
    if amount_cents.to_i <= 0
      "Amount is zero or negative (refund/credit) — Mercury reimbursements must be positive"
    elsif !reimbursable && for_user.skip_non_reimbursable?
      "Non-reimbursable (company-paid) expense; skipped per settings"
    elsif !reimbursed_externally && !for_user.import_unreimbursed?
      "Expensify report is not reimbursed yet (status: #{expensify_report_status.presence || 'unknown'}); " \
        "enable \"Import unreimbursed expenses\" in Settings to send it as an open reimbursement"
    end
  end
end
