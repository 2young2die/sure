require "test_helper"

class CompanyStakesControllerTest < ActionDispatch::IntegrationTest
  include AccountableResourceInterfaceTest

  setup do
    sign_in @user = users(:family_admin)
    @account = @user.family.accounts.create!(
      name: "GmbH", balance: 1_000_000, currency: "USD", owner: @user,
      accountable: CompanyStake.new(company_value: 3_000_000, own_shares: 8_500, total_shares: 25_500)
    )
  end

  test "works out the balance from the company value and the shares" do
    account = create_stake

    assert_redirected_to account
    assert_equal 1_000_000, account.balance
    assert_equal 8_500, account.opening_anchor_balance
    assert_equal 5.years.ago.to_date, account.opening_anchor_date
    assert_equal Money.new(991_500, "USD"), account.company_stake.trend.value

    today = account.valuations.reconciliation.sole.entry
    assert_equal [ Date.current, 1_000_000 ], [ today.date, today.amount ]
    assert_includes today.notes, "8,500 of 25,500 (33.33%)"
  end

  test "the form as rendered creates an account in the chosen currency" do
    get new_company_stake_path(step: "manual")
    assert_difference -> { CompanyStake.count } do
      submit_form(
        "account[name]" => "GmbH", "account[currency]" => "EUR",
        "account[accountable_attributes][company_value]" => "2500000.00",
        "account[accountable_attributes][own_shares]" => "8500",
        "account[accountable_attributes][total_shares]" => "25500",
        "account[accountable_attributes][initial_balance]" => "8500.00"
      )
    end

    account = Account.where(accountable_type: "CompanyStake").order(:created_at).last
    assert_equal [ "EUR", BigDecimal("833333.33"), 8_500 ], [ account.currency, account.balance, account.opening_anchor_balance ]
  end

  test "the edit form as rendered changes only what was edited" do
    account = create_stake
    get edit_company_stake_path(account)
    submit_form("account[accountable_attributes][company_value]" => "6000000.00")

    assert_redirected_to account_path(account)
    account.reload
    assert_equal [ "USD", 2_000_000, 8_500 ], [ account.currency, account.balance, account.opening_anchor_balance ]
    assert_equal 5.years.ago.to_date, account.opening_anchor_date
  end

  test "ignores a submitted balance" do
    assert_equal 1_000_000, create_stake(balance: 5).balance
  end

  test "does not create an account without the figures or with impossible ones" do
    assert_no_difference "Account.count" do
      post company_stakes_path, params: { account: { name: "GmbH", currency: "USD", accountable_type: "CompanyStake" } }
      assert_response :unprocessable_entity

      post company_stakes_path, params: stake_params(own_shares: 30_000)
      assert_response :unprocessable_entity
      assert_includes response.body, "Your shares must be less than or equal to"
    end
  end

  test "a new company value updates the balance and leaves the purchase price" do
    account = create_stake

    travel 1.year do
      sign_in @user
      patch company_stake_path(account), params: { account: { accountable_attributes: {
        id: account.accountable_id, company_value: 3_600_000, own_shares: 8_500, total_shares: 25_500,
        initial_balance: "8500.00", initial_balance_shown: "8500.0"
      } } }

      assert_redirected_to account_path(account)
      account.reload
      assert_equal 1_200_000, account.balance
      assert_equal 8_500, account.opening_anchor_balance
      assert_equal [ 1_000_000, 1_200_000 ], account.entries.valuations.order(:date).last(2).map { |entry| entry.amount.to_i }
      assert_includes account.entries.valuations.find_by(date: Date.current).notes, "$3,600,000.00"
    end
  end

  test "a second correction on the same day replaces its own note but not the user's" do
    account = create_stake
    entry = account.valuations.reconciliation.sole.entry

    revalue(account, 6_000_000)
    assert_includes entry.reload.notes, "$6,000,000.00"

    entry.update!(notes: "From the accountant")
    revalue(account, 9_000_000)
    assert_equal [ 3_000_000, "From the accountant" ], [ entry.reload.amount.to_i, entry.notes ]
  end

  test "renaming keeps a value recorded by hand" do
    account = create_stake
    account.set_current_balance(900_000)

    patch company_stake_path(account), params: { account: { name: "Renamed", accountable_attributes: {
      id: account.accountable_id, company_value: "3000000.00", own_shares: "8500", total_shares: "25500"
    } } }

    assert_equal [ "Renamed", 900_000 ], [ account.reload.name, account.balance.to_i ]
    get account_path(account, tab: "overview")
    assert_includes response.body, "This value was set by hand"
  end

  test "shows the figures on the overview and in the edit form" do
    get account_path(@account, tab: "overview")
    assert_response :success
    assert_includes response.body, "8,500 of 25,500 (33.33%)"
    assert_includes response.body, "$3,000,000.00"

    get edit_company_stake_path(@account)
    assert_select "input[name='account[accountable_attributes][own_shares]'][value='8500']"
    assert_select "input[name='account[balance]']", count: 0
  end

  test "is offered as an account type" do
    get new_account_path
    assert_select "a[href*='#{new_company_stake_path}']", text: /Company Stake/
  end

  private
    # Posts the rendered form's own fields, as a browser would, so a field the
    # form lost is missed here too.
    def submit_form(values)
      form = css_select("form[action^='/company_stakes']").sole
      fields = form.css("input[name], select[name], textarea[name]").reject { |field| field["disabled"] || field["type"].in?(%w[file checkbox radio submit]) }
      params = fields.to_h do |field|
        [ field["name"], field.name == "select" ? field.at_css("option[selected]")&.[]("value") : field["value"].to_s ]
      end
      assert_empty values.keys - params.keys

      post form["action"], params: Rack::Utils.parse_nested_query(Rack::Utils.build_query(params.merge(values).compact))
    end

    def stake_params(balance: nil, **figures)
      { account: {
        name: "GmbH", balance: balance, currency: "USD", accountable_type: "CompanyStake", opening_balance_date: 5.years.ago.to_date,
        accountable_attributes: { company_value: 3_000_000, own_shares: 8_500, total_shares: 25_500, initial_balance: 8_500, **figures }
      }.compact }
    end

    def create_stake(**options)
      post company_stakes_path, params: stake_params(**options)
      Account.where(accountable_type: "CompanyStake").order(:created_at).last
    end

    def revalue(account, company_value)
      patch company_stake_path(account), params: { account: { accountable_attributes: { id: account.accountable_id, company_value: company_value } } }
    end
end
