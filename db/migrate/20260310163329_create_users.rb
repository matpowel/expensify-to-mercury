class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :email
      t.string :password_digest
      t.string :expensify_partner_user_id
      t.string :expensify_partner_user_secret
      t.string :mercury_api_token
      t.string :mercury_account_id

      t.timestamps
    end
    add_index :users, :email, unique: true
  end
end
