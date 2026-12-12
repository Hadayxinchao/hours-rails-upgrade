# Phase 2, step 6: AI requests run in a background job (a Claude call takes
# longer than Rack::Timeout allows a web request). The row is created when the
# user asks, the job fills in the result, and the page polls it by token.
class AddAsyncFieldsToAiRequests < ActiveRecord::Migration[8.1]
  def change
    change_table :ai_requests, bulk: true do |t|
      t.uuid :token, null: false, default: -> { "gen_random_uuid()" }
      t.jsonb :input
      t.jsonb :result
      t.string :error_message
    end
    add_index :ai_requests, :token, unique: true
  end
end
