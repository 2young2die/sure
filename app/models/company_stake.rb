# Shares in a company that has no market price, such as a GmbH. The user enters
# what the whole company is worth and how many of its shares they hold; the
# account's balance is their part of it.
class CompanyStake < ApplicationRecord
  include Accountable, PurchaseAnchored

  validates :company_value, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :own_shares, numericality: { greater_than: 0 }, allow_nil: true
  validates :total_shares, numericality: { greater_than: 0 }, allow_nil: true
  validates :own_shares, comparison: { less_than_or_equal_to: :total_shares }, if: -> { own_shares && total_shares }

  # The held part of the company value, or nil until all three figures are known.
  # Shares rather than a percentage, so a third stays exactly a third.
  def share_value(currency)
    return nil unless company_value && own_shares && total_shares&.positive?

    (company_value * own_shares / total_shares).round(Money::Currency.new(currency).default_precision)
  end

  def ownership_percent
    return nil unless own_shares && total_shares&.positive?

    own_shares * 100 / total_shares
  end

  class << self
    def color
      "#7A5AF8"
    end

    def icon
      "building-2"
    end

    def classification
      "asset"
    end
  end
end
