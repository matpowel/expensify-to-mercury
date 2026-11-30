class CreateExpenses < ActiveRecord::Migration[8.1]
  def change
    create_table :expenses do |t|
      t.references :user, null: false, foreign_key: true

      t.string :merchant, null: false
      t.integer :amount_cents, null: false
      t.string :currency, null: false, default: "USD"
      t.date :expense_date, null: false
      t.string :category
      t.text :description
      t.text :receipt_url

      # Expensify provenance
      t.string :expensify_transaction_id
      t.string :expensify_report_id
      t.string :expensify_report_status
      t.boolean :reimbursable, null: false, default: true
      # True when the expense was already paid back (or never owed) outside Mercury,
      # so the Mercury reimbursement must be marked "paid outside Mercury".
      t.boolean :reimbursed_externally, null: false, default: true

      # Mercury state
      t.string :mercury_reimbursement_id
      t.string :mercury_idempotency_key
      t.datetime :mercury_marked_paid_at
      t.datetime :synced_at

      t.integer :status, null: false, default: 0
      t.text :status_message

      t.timestamps
    end

    add_index :expenses, :status
    add_index :expenses, [ :user_id, :expensify_transaction_id ],
              unique: true,
              where: "expensify_transaction_id IS NOT NULL",
              name: "index_expenses_on_user_and_expensify_transaction_id"
  end
end
