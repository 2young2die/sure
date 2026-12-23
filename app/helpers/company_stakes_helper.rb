module CompanyStakesHelper
  def company_shares_label(stake)
    return nil unless stake.ownership_percent

    t("company_stakes.shares_label",
      own: number_with_precision(stake.own_shares, precision: 4, strip_insignificant_zeros: true, delimiter: t("number.format.delimiter")),
      total: number_with_precision(stake.total_shares, precision: 4, strip_insignificant_zeros: true, delimiter: t("number.format.delimiter")),
      percent: number_to_percentage(stake.ownership_percent, precision: 2))
  end
end
