class CreateExpenses < ActiveRecord::Migration[8.1]
  def change
    create_table :expenses do |t|
      t.references :user, null: false, foreign_key: true
      t.string :expensify_report_id
      t.string :expensify_transaction_id
      t.string :merchant, null: false
      t.integer :amount_cents, null: false
      t.string :currency, null: false, default: "USD"
      t.date :expense_date, null: false
      t.string :category
      t.text :description
      t.string :receipt_url
      t.string :receipt_filename
      t.integer :status, null: false, default: 0
      t.string :mercury_transaction_id
      t.datetime :synced_at

      t.timestamps
    end

    add_index :expenses, [ :user_id, :expensify_transaction_id ],
              unique: true,
              where: "expensify_transaction_id IS NOT NULL",
              name: "index_expenses_on_user_and_expensify_transaction_id"
    add_index :expenses, :status
  end
end
