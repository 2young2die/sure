class AddOwnerToEnableBankingItems < ActiveRecord::Migration[8.1]
  def change
    # Nullable and not backfilled, as for plaid_items: a connection without an
    # owner is manageable by admins only, which is how all of them behaved.
    add_reference :enable_banking_items, :owner, type: :uuid, null: true, index: true
    add_foreign_key :enable_banking_items, :users, column: :owner_id, on_delete: :nullify
  end
end
