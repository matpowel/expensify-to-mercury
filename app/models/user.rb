class User < ApplicationRecord
  has_secure_password

  has_many :expenses, dependent: :destroy
  has_many :sync_logs, dependent: :destroy

  validates :email, presence: true,
                    uniqueness: { case_sensitive: false },
                    format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :password, length: { minimum: 8 }, allow_nil: true

  before_save :downcase_email

  def expensify_configured?
    expensify_partner_user_id.present? && expensify_partner_user_secret.present?
  end

  def mercury_configured?
    mercury_api_token.present? && mercury_account_id.present?
  end

  def fully_configured?
    expensify_configured? && mercury_configured?
  end

  private

  def downcase_email
    self.email = email.downcase
  end
end
