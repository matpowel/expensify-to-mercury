# Orchestrates the Expensify → Mercury migration for one user.
#
# For every eligible expense:
#   1. Create a Mercury reimbursement request (idempotent via a stored key).
#   2. If the expense was already reimbursed in Expensify (or was company-paid),
#      immediately mark it "paid outside Mercury" so Mercury never pays it out.
#      If that fails, the reimbursement is cancelled so it can't be approved
#      and paid by mistake; the expense is retried on the next run.
#
# Progress is written to the SyncLog as it goes so the UI can show it live.
class SyncService
  def initialize(user, sync_log, expensify: nil, mercury: nil)
    @user = user
    @sync_log = sync_log
    @expensify = expensify || ExpensifyService.new(user)
    @mercury = mercury || MercuryService.new(user)
    @category_ids = nil
  end

  # Full run: export the entire Expensify history, store new expenses, then
  # upload everything that hasn't reached Mercury yet.
  def run_expensify_import
    start!("Exporting reports from Expensify…")

    result = @expensify.fetch_expenses(start_date: @user.history_start_date) do |from, to, count|
      @sync_log.increment!(:expenses_fetched, count)
      progress!("Exported Expensify reports from #{from} to #{to} (#{count} expenses)")
    end
    return fail!(result.error) unless result.success

    upsert_expenses(result.data)
    upload(candidates)
    complete!
  rescue => e
    fail!("#{e.class}: #{e.message}")
  end

  # Upload already-imported expenses (CSV, manual, or previously failed/skipped).
  def upload_pending
    start!("Uploading expenses to Mercury…")
    upload(candidates)
    complete!
  rescue => e
    fail!("#{e.class}: #{e.message}")
  end

  private

  # Everything not yet fully in Mercury. Skipped expenses are re-evaluated in
  # case settings changed or their Expensify report has since been reimbursed.
  def candidates
    @user.expenses.where(status: [ :pending, :failed, :skipped ]).by_date
  end

  def upsert_expenses(rows)
    progress!("Saving #{rows.size} expenses…")
    rows.each do |attrs|
      expense = @user.expenses.find_by(expensify_transaction_id: attrs[:expensify_transaction_id])

      if expense.nil?
        @user.expenses.create!(attrs.merge(status: :pending))
      elsif !expense.synced? && !expense.in_mercury?
        # Not in Mercury yet: refresh from Expensify (report may now be reimbursed).
        expense.update!(attrs.merge(status: :pending))
      end
    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.warn("[Sync] Could not save Expensify transaction #{attrs[:expensify_transaction_id]}: #{e.message}")
    end
  end

  def upload(scope)
    expenses = scope.to_a
    @sync_log.update!(expenses_total: expenses.size)

    expenses.each_with_index do |expense, index|
      progress!("Uploading #{index + 1} of #{expenses.size} to Mercury…") if (index % 10).zero?
      outcome = upload_expense(expense)
      @sync_log.increment!(:"expenses_#{outcome}")
    end
  end

  # Returns :synced, :failed or :skipped.
  def upload_expense(expense)
    unless expense.in_mercury?
      if (reason = expense.ineligibility_reason(for_user: @user))
        expense.update!(status: :skipped, status_message: reason)
        return :skipped
      end

      key = expense.mercury_idempotency_key.presence || SecureRandom.uuid
      expense.update!(mercury_idempotency_key: key) if expense.mercury_idempotency_key != key

      created = @mercury.create_reimbursement(
        amount_cents: expense.amount_cents,
        currency: expense.currency,
        date_paid_for: expense.expense_date,
        merchant_name: expense.merchant,
        notes: reimbursement_notes(expense),
        category_id: category_id_for(expense.category),
        idempotency_key: "#{key}-create"
      )
      unless created.success && created.data["id"].present?
        expense.update!(status: :failed, status_message: created.error || "Mercury did not return a reimbursement id")
        return :failed
      end
      expense.update!(mercury_reimbursement_id: created.data["id"])
    end

    if expense.reimbursed_externally? && expense.mercury_marked_paid_at.nil?
      return :failed unless mark_paid(expense)
      expense.update!(status: :synced, synced_at: Time.current,
                      status_message: "Reimbursement created and marked as paid outside Mercury")
    else
      expense.update!(status: :synced, synced_at: Time.current,
                      status_message: expense.reimbursed_externally? ? nil : "Open reimbursement request in Mercury — awaiting approval and payout")
    end
    :synced
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.error("[Sync] Expense #{expense.id}: #{e.class}: #{e.message}")
    expense.update_columns(status: Expense.statuses[:failed], status_message: e.message) rescue nil
    :failed
  end

  def mark_paid(expense)
    reimbursement_id = expense.mercury_reimbursement_id
    key = "#{expense.mercury_idempotency_key}-mark-paid-#{SecureRandom.hex(4)}"
    marked = @mercury.mark_reimbursement_paid(reimbursement_id, note: mark_paid_note(expense), idempotency_key: key)

    if marked.success
      expense.update!(mercury_marked_paid_at: Time.current)
      return true
    end

    cancelled = @mercury.cancel_reimbursement(reimbursement_id, idempotency_key: "#{expense.mercury_idempotency_key}-cancel")
    if cancelled.success
      expense.update!(
        status: :failed,
        mercury_reimbursement_id: nil,
        mercury_idempotency_key: nil,
        status_message: "Could not mark as paid outside Mercury (#{marked.error}). " \
                        "The reimbursement was cancelled so it can't be paid out; it will be recreated on the next run."
      )
    else
      Rails.logger.error("[Sync] Reimbursement #{reimbursement_id} could not be marked paid or cancelled")
      expense.update!(
        status: :failed,
        status_message: "ACTION NEEDED: Mercury reimbursement #{reimbursement_id} was created but could not be " \
                        "marked as paid (#{marked.error}) or cancelled (#{cancelled.error}). Mark it paid or cancel " \
                        "it in Mercury before anyone approves it. The next run will retry marking it paid."
      )
    end
    false
  end

  def reimbursement_notes(expense)
    lines = []
    lines << expense.description if expense.description.present?
    lines << "Category: #{expense.category}" if expense.category.present?
    lines << "Receipt: #{expense.receipt_url}" if expense.receipt_url.present?
    if expense.expensify_report_id.present?
      lines << "Expensify report #{expense.expensify_report_id}" +
               (expense.expensify_report_status.present? ? " (#{expense.expensify_report_status})" : "")
    end
    lines << "Expensify transaction #{expense.expensify_transaction_id}" if expense.from_expensify?
    lines << "Company-paid (non-reimbursable) in Expensify" unless expense.reimbursable?
    lines << "Imported by expensify-to-mercury"
    lines.join("\n")
  end

  def mark_paid_note(expense)
    if !expense.reimbursable?
      "Company-paid expense imported from Expensify; no reimbursement owed."
    elsif expense.from_expensify?
      "Already reimbursed via Expensify (report #{expense.expensify_report_id}, #{expense.expensify_report_status})."
    else
      "Historical expense imported as already reimbursed."
    end
  end

  # Map Expensify category names onto Mercury custom categories by name.
  def category_id_for(name)
    return nil if name.blank?
    @category_ids ||= begin
      result = @mercury.reimbursement_categories
      if result.success
        result.data.to_h { |c| [ c["name"].to_s.strip.downcase, c["id"] ] }
      else
        Rails.logger.warn("[Sync] Could not load Mercury categories: #{result.error}")
        {}
      end
    end
    @category_ids[name.strip.downcase]
  end

  def start!(message)
    @sync_log.update!(status: :running, started_at: Time.current, progress_message: message, error_message: nil)
  end

  def progress!(message)
    @sync_log.update_columns(progress_message: message, updated_at: Time.current)
  end

  def complete!
    @sync_log.update!(status: :completed, completed_at: Time.current, progress_message: nil)
    @sync_log
  end

  def fail!(message)
    @sync_log.update!(status: :failed, completed_at: Time.current, error_message: message, progress_message: nil)
    @sync_log
  end
end
