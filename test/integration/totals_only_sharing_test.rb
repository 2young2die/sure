require "test_helper"

class TotalsOnlySharingTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  SECRET = "Hidden Surprise Booking".freeze

  setup do
    @account = accounts(:depository)
    @account.update!(name: "Hidden Checking")
    @entry = create_transaction(account: @account, name: SECRET, date: Date.current, amount: 4321.09, category: categories(:food_and_drink))
    @share = account_shares(:depository_shared_with_member)
    @share.update!(permission: "totals_only")
  end

  test "the owner can choose the level in the sharing dialog" do
    sign_in users(:family_admin)
    get account_sharing_path(@account)
    assert_select "option[value=totals_only][selected]"

    @share.update!(permission: "read_only")
    patch account_sharing_path(@account), params: {
      sharing: { members: { "0" => { user_id: users(:family_member).id, shared: "1", permission: "totals_only" } } }
    }

    assert @share.reload.totals_only?
  end

  test "no page the member opens names the account or its entries" do
    sign_in users(:family_member)

    [
      root_path, accounts_path, transactions_path, transactions_path(q: { search: SECRET }),
      transactions_path(q: { account_ids: [ @account.id ] }), reports_path, budgets_path
    ].each do |path|
      get path
      follow_redirect! while response.redirect?

      assert_response :success, path
      # The search box echoes the term back.
      assert_no_match(/#{SECRET}/, response.body.gsub(/value="#{SECRET}"/, "")) unless path.include?("search")
      assert_no_match(/Hidden Checking/, response.body, path)
      assert_no_match(/#{@entry.entryable_id}|#{@entry.id}/, response.body, path)
    end
  end

  test "the member cannot open the account, its sharing or an entry" do
    sign_in users(:family_member)

    [ account_path(@account), account_sharing_path(@account), transaction_path(@entry) ].each do |path|
      get path
      assert_response :not_found, path
    end
  end

  test "the member cannot lift the restriction" do
    sign_in users(:family_member)

    patch account_sharing_path(@account), params: {
      sharing: { members: { "0" => { user_id: users(:family_member).id, shared: "1", permission: "full_control" } } }
    }

    assert_response :not_found
    assert @share.reload.totals_only?
  end

  test "the report's category table counts the entry until a filter narrows it" do
    @account.family.entries.where.not(id: @entry.id).delete_all
    sign_in users(:family_member)

    get reports_path
    assert_select "[data-section-key=transactions_breakdown]", text: /4,321\.09/

    [
      { filter_amount_min: 4000 }, { filter_account_id: @account.id }, { filter_date_start: Date.current.to_s },
      { filter_tag_ids: [ tags(:one).id ] }
    ].each do |filter|
      get reports_path(filter)
      follow_redirect! while response.redirect?
      assert_response :success
      assert_select "[data-section-key=transactions_breakdown]", text: /4,321\.09/, count: 0
    end
  end
end
