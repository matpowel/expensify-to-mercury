# Orchestrates the full sync from Expensify to Mercury
class SyncService
  def initialize(user, sync_log)
    @user = user
    @sync_log = sync_log
    @expensify = ExpensifyService.new(user)
    @mercury = MercuryService.new(user)
  end

  # Run a full sync: fetch from Expensify, then upload to Mercury.
  # start_date: optional Date to fetch expenses from
  def run(start_date: nil)
    @sync_log.update!(status: :running, started_at: Time.current)

    # Step 1: Fetch expenses from Expensify
    last_sync = @user.sync_logs.completed.order(completed_at: :desc).first
    effective_start = start_date || last_sync&.completed_at&.to_date

    result = @expensify.fetch_expenses(start_date: effective_start)

    unless result.success
      fail_sync!(result.error)
      return @sync_log
    end

    # Step 2: Persist new expenses (skip already-known ones)
    new_expenses = upsert_expenses(result.data)

    # Step 3: Upload each expense to Mercury
    total   = new_expenses.count
    synced  = 0
    failed  = 0

    new_expenses.each do |expense|
      upload_result = upload_expense_with_receipt(expense)
      if upload_result
        synced += 1
      else
        failed += 1
      end
    end

    @sync_log.update!(
      status: :completed,
      completed_at: Time.current,
      expenses_total: total,
      expenses_synced: synced,
      expenses_failed: failed
    )

    @sync_log
  rescue => e
    fail_sync!(e.message)
    @sync_log
  end

  # Upload a batch of already-imported expenses to Mercury (for CSV-imported expenses).
  def upload_pending(expenses)
    @sync_log.update!(status: :running, started_at: Time.current, expenses_total: expenses.count)

    synced = 0
    failed = 0

    expenses.each do |expense|
      upload_result = upload_expense_with_receipt(expense)
      if upload_result
        synced += 1
      else
        failed += 1
      end
    end

    @sync_log.update!(
      status: :completed,
      completed_at: Time.current,
      expenses_synced: synced,
      expenses_failed: failed
    )

    @sync_log
  rescue => e
    fail_sync!(e.message)
    @sync_log
  end

  private

  def upsert_expenses(expense_data)
    new_records = []
    expense_data.each do |attrs|
      transaction_id = attrs[:expensify_transaction_id]
      # Skip if already synced (dedup)
      next if transaction_id.present? &&
              @user.expenses.exists?(expensify_transaction_id: transaction_id)

      expense = @user.expenses.create(attrs.merge(status: :pending))
      new_records << expense if expense.persisted?
    end
    new_records
  end

  def upload_expense_with_receipt(expense)
    # Optionally download receipt first
    receipt_data = nil
    if expense.receipt_url.present?
      receipt_result = @expensify.download_receipt(expense.receipt_url)
      receipt_data = receipt_result.data if receipt_result.success
    end

    result = @mercury.upload_expense(expense, receipt_data: receipt_data)

    if result.success
      expense.update!(
        status: :synced,
        mercury_transaction_id: result.data[:mercury_transaction_id],
        synced_at: Time.current
      )
      true
    else
      expense.update!(status: :failed)
      Rails.logger.error("Failed to sync expense #{expense.id}: #{result.error}")
      false
    end
  end

  def fail_sync!(error_message)
    @sync_log.update!(
      status: :failed,
      completed_at: Time.current,
      error_message: error_message
    )
  end
end
