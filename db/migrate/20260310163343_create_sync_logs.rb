class CreateSyncLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :sync_logs do |t|
      t.references :user, null: false, foreign_key: true
      t.string :kind, null: false, default: "expensify"
      t.integer :status, null: false, default: 0
      t.datetime :started_at
      t.datetime :completed_at
      t.integer :expenses_fetched, null: false, default: 0
      t.integer :expenses_total, null: false, default: 0
      t.integer :expenses_synced, null: false, default: 0
      t.integer :expenses_failed, null: false, default: 0
      t.integer :expenses_skipped, null: false, default: 0
      t.text :progress_message
      t.text :error_message

      t.timestamps
    end
  end
end
