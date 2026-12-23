class AllowTotalsOnlyAccountShares < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :account_shares, name: "chk_account_shares_permission"
    add_check_constraint :account_shares, "permission IN ('full_control', 'read_write', 'read_only', 'totals_only')", name: "chk_account_shares_permission"
  end

  # Older code treats any share as access, so these shares must go.
  def down
    execute "DELETE FROM account_shares WHERE permission = 'totals_only'"
    remove_check_constraint :account_shares, name: "chk_account_shares_permission"
    add_check_constraint :account_shares, "permission IN ('full_control', 'read_write', 'read_only')", name: "chk_account_shares_permission"
  end
end
