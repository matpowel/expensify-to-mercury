class CreateSyncLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :sync_logs do |t|
      t.references :user, null: false, foreign_key: true
      t.integer :status
      t.integer :expenses_total
      t.integer :expenses_synced
      t.integer :expenses_failed
      t.datetime :started_at
      t.datetime :completed_at
      t.text :error_message

      t.timestamps
    end
  end
end
