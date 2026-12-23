require "test_helper"

class AccountShare::TotalsOnlyTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @owner = users(:family_admin)
    @member = users(:family_member)
    @family = @member.family
    @account = accounts(:depository)
    @share = account_shares(:depository_shared_with_member)
    @share.update!(permission: "totals_only")
    @period = Period.custom(start_date: Date.new(2021, 3, 1), end_date: Date.new(2021, 3, 31))
  end

  test "grants no access to the account" do
    [
      @member.accessible_accounts,
      @member.finance_accounts,
      @family.accounts.writable_by(@member),
      @family.accounts.annotatable_by(@member)
    ].each { |accounts| assert_not_includes accounts, @account }

    assert_nil @account.permission_for(@member)
    assert_not @account.shared_with?(@member)
    assert_not Account.includes(:account_shares).find(@account.id).shared_with?(@member)
    assert_not_includes @family.accounts.accessible_by_all_active_members, @account
  end

  test "counts in the member's totals accounts" do
    assert_includes @member.totals_accounts, @account
    assert_not_includes @member.totals_accounts, accounts(:investment).tap { |a| a.account_shares.destroy_all }
  end

  test "always counts, even when the member had opted out before" do
    @share.update!(permission: "read_only", include_in_finances: false)
    @share.update!(permission: "totals_only")

    assert @share.reload.include_in_finances?
  end

  test "category totals include the hidden account's spending" do
    create_transaction(account: @account, date: Date.new(2021, 3, 5), amount: 70, category: categories(:food_and_drink))

    total = statement.expense_totals(period: @period).category_totals.find { |ct| ct.category.id == categories(:food_and_drink).id }

    assert_equal 70, total.total
    assert_equal 70, statement.totals_for(@period).expense_money.amount
  end

  test "without a share the spending does not count" do
    create_transaction(account: @account, date: Date.new(2021, 3, 5), amount: 70, category: categories(:food_and_drink))
    @share.destroy!

    assert_equal 0, statement.expense_totals(period: @period).total
  end

  test "sums filtered by tag or account leave the hidden account out" do
    tag = tags(:one)
    create_transaction(account: @account, date: Date.new(2021, 3, 5), amount: 70, tags: [ tag ])

    assert_equal 0, statement.expense_totals(period: @period, tag_ids: [ tag.id ]).total
    assert_equal 0, statement.totals_for(@period, tag_ids: [ tag.id ]).expense_money.amount
    assert_equal 0, statement.totals_for(@period, account_ids: [ @account.id ]).expense_money.amount
  end

  test "the hidden account is not offered as a filter" do
    assert_not_includes statement.eligible_accounts, @account
  end

  test "net worth leaves the hidden balance out" do
    with_hidden = BalanceSheet.new(@family, user: @member).net_worth
    @share.destroy!

    assert_equal BalanceSheet.new(@family, user: @member.reload).net_worth, with_hidden
  end

  private

    def statement
      IncomeStatement.new(@family, user: @member)
    end
end
