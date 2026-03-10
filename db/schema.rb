# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_03_10_163343) do
  create_table "expenses", force: :cascade do |t|
    t.integer "amount_cents", null: false
    t.string "category"
    t.datetime "created_at", null: false
    t.string "currency", default: "USD", null: false
    t.text "description"
    t.date "expense_date", null: false
    t.string "expensify_report_id"
    t.string "expensify_transaction_id"
    t.string "merchant", null: false
    t.string "mercury_transaction_id"
    t.string "receipt_filename"
    t.string "receipt_url"
    t.integer "status", default: 0, null: false
    t.datetime "synced_at"
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.index ["status"], name: "index_expenses_on_status"
    t.index ["user_id", "expensify_transaction_id"], name: "index_expenses_on_user_and_expensify_transaction_id", unique: true, where: "expensify_transaction_id IS NOT NULL"
    t.index ["user_id"], name: "index_expenses_on_user_id"
  end

  create_table "sync_logs", force: :cascade do |t|
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.text "error_message"
    t.integer "expenses_failed"
    t.integer "expenses_synced"
    t.integer "expenses_total"
    t.datetime "started_at"
    t.integer "status"
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.index ["user_id"], name: "index_sync_logs_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email"
    t.string "expensify_partner_user_id"
    t.string "expensify_partner_user_secret"
    t.string "mercury_account_id"
    t.string "mercury_api_token"
    t.string "password_digest"
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
  end

  add_foreign_key "expenses", "users"
  add_foreign_key "sync_logs", "users"
end
