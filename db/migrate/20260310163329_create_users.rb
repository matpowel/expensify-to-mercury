class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :email, null: false
      t.string :password_digest, null: false

      # API credentials — encrypted at rest with Active Record Encryption
      t.text :expensify_partner_user_id
      t.text :expensify_partner_user_secret
      t.text :mercury_api_token

      # Migration preferences
      t.date :expensify_history_start_date
      t.boolean :mercury_sandbox, null: false, default: false
      t.boolean :import_unreimbursed, null: false, default: false
      t.boolean :skip_non_reimbursable, null: false, default: false

      t.timestamps
    end
    add_index :users, :email, unique: true
  end
end
