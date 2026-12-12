# Phase 2, step 5: every Claude API call is recorded with its token usage, for
# the per-user daily limit and to see what the feature costs.
class CreateAiRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :ai_requests do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, type: :integer
      t.string :kind, null: false # "entry_suggestion" or "client_summary"
      t.string :model
      t.string :status, null: false # "ok", "refused", "error"
      t.integer :input_tokens, null: false, default: 0
      t.integer :output_tokens, null: false, default: 0
      t.integer :cache_read_input_tokens, null: false, default: 0
      t.integer :duration_ms
      t.timestamps
    end
    add_index :ai_requests, %i[user_id created_at]
  end
end
