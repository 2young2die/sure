require "test_helper"

class CompanyStakeTest < ActiveSupport::TestCase
  setup do
    @stake = CompanyStake.new(company_value: 3_000_000, own_shares: 8_500, total_shares: 25_500)
  end

  test "a third of the company is exactly a third of its value" do
    assert_equal 1_000_000, @stake.share_value("EUR")
    assert_in_delta 33.33, @stake.ownership_percent, 0.01
  end

  test "rounds to the currency's precision" do
    @stake.company_value = 100
    assert_equal BigDecimal("33.33"), @stake.share_value("EUR")
    assert_equal 33, @stake.share_value("JPY")
  end

  test "has no value until all figures are known" do
    assert_nil CompanyStake.new.share_value("EUR")
    assert_nil CompanyStake.new(company_value: 1, own_shares: 1, total_shares: 0).share_value("EUR")
    assert CompanyStake.new.valid?
  end

  test "rejects more shares than the company has" do
    @stake.own_shares = 25_501
    assert_not @stake.valid?
    assert @stake.errors.of_kind?(:own_shares, :less_than_or_equal_to)
  end

  test "counts as a non-cash asset" do
    account = families(:empty).accounts.create!(name: "GmbH", balance: 1_000_000, currency: "EUR", accountable: @stake)
    assert_equal :non_cash, account.balance_type
    assert_equal "asset", account.classification
  end
end
