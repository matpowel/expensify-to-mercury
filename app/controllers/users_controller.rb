class UsersController < ApplicationController
  skip_before_action :require_login, only: [ :new, :create ]
  before_action :require_open_signups, only: [ :new, :create ]
  rate_limit to: 10, within: 10.minutes, only: :create, with: -> { redirect_to signup_path, alert: "Too many attempts. Try again later." }

  def new
    return redirect_to dashboard_path if logged_in?
    @user = User.new
  end

  def create
    @user = User.new(params.require(:user).permit(:email, :password, :password_confirmation))

    if @user.save
      reset_session
      session[:user_id] = @user.id
      redirect_to edit_user_path(@user), notice: "Account created! Add your Expensify and Mercury credentials to get started."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @user = current_user
  end

  def update
    @user = current_user

    if @user.update(settings_params)
      redirect_to edit_user_path(@user), notice: "Settings updated successfully."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # POST /settings/verify — test both API connections with read-only calls
  def verify
    expensify = current_user.expensify_configured? ? ExpensifyService.new(current_user).verify_credentials : nil
    mercury = current_user.mercury_configured? ? MercuryService.new(current_user).verify_credentials : nil

    messages = []
    messages << connection_message("Expensify", expensify) { |d| "#{d[:policy_count]} workspace(s) visible" }
    messages << connection_message("Mercury", mercury) { |d| "#{d[:account_count]} account(s) visible" }

    ok = [ expensify, mercury ].compact.all?(&:success) && expensify && mercury
    redirect_to edit_user_path(current_user), (ok ? :notice : :alert) => messages.join(" · ")
  end

  private

  def connection_message(name, result)
    return "#{name}: not configured" if result.nil?
    result.success ? "#{name}: connected (#{yield(result.data)})" : "#{name}: #{result.error}"
  end

  # Blank secret fields keep the stored value, so the form never has to echo secrets back.
  def settings_params
    permitted = params.require(:user).permit(
      :email, :password, :password_confirmation,
      :expensify_partner_user_id, :expensify_partner_user_secret, :mercury_api_token,
      :expensify_history_start_date, :mercury_sandbox, :import_unreimbursed, :skip_non_reimbursable
    )
    %i[expensify_partner_user_secret mercury_api_token password password_confirmation].each do |key|
      permitted.delete(key) if permitted[key].blank?
    end
    permitted
  end

  def require_open_signups
    return if User.signups_open?
    redirect_to login_path, alert: "Sign-ups are disabled. Ask the administrator for an account."
  end
end
