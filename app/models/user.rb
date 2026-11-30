class User < ApplicationRecord
  # Expensify launched in 2008, so this window covers every possible report.
  DEFAULT_HISTORY_START = Date.new(2008, 1, 1)

  has_secure_password

  has_many :expenses, dependent: :destroy
  has_many :sync_logs, dependent: :destroy

  encrypts :expensify_partner_user_id
  encrypts :expensify_partner_user_secret
  encrypts :mercury_api_token

  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :expensify_partner_user_id, :expensify_partner_user_secret, :mercury_api_token,
             with: ->(value) { value.strip.presence }

  validates :email, presence: true,
                    uniqueness: { case_sensitive: false },
                    format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :password, length: { minimum: 8 }, allow_nil: true
  validate :history_start_not_in_future

  # Open signup is only allowed for the very first account (the owner),
  # or when ALLOW_SIGNUPS=true is set explicitly.
  def self.signups_open?
    ENV["ALLOW_SIGNUPS"] == "true" || !exists?
  end

  def expensify_configured?
    expensify_partner_user_id.present? && expensify_partner_user_secret.present?
  end

  def mercury_configured?
    mercury_api_token.present?
  end

  def fully_configured?
    expensify_configured? && mercury_configured?
  end

  def history_start_date
    expensify_history_start_date || DEFAULT_HISTORY_START
  end

  def sync_in_progress?
    sync_logs.active.exists?
  end

  private

  def history_start_not_in_future
    if expensify_history_start_date.present? && expensify_history_start_date > Date.current
      errors.add(:expensify_history_start_date, "can't be in the future")
    end
  end
end
