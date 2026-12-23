class CompanyStakesController < ApplicationController
  include AccountableResource

  VALUE_ATTRIBUTES = %w[company_value own_shares total_shares].freeze

  permitted_accountable_attributes(
    :id, :company_value, :own_shares, :total_shares,
    :initial_balance, :initial_balance_shown, :purchase_date
  )

  def create
    super
    note_valuation if @account&.persisted?
  end

  def update
    previous_note = valuation_note
    super
    note_valuation(replacing: previous_note) if account_updated? && @revalued
  end

  private
    # The balance is worked out from the company's value, never typed in. On an
    # edit it follows only when one of those figures changed, so renaming the
    # account does not undo a value recorded by hand.
    def account_params
      super.tap do |attributes|
        attributes.delete(:balance)
        submitted = attributes[:accountable_attributes]&.slice(*VALUE_ATTRIBUTES)
        next if submitted.blank?

        stake = @account&.persisted? ? CompanyStake.new(stored_figures) : CompanyStake.new
        stake.assign_attributes(submitted)
        next if @account&.persisted? && !@revalued && stake.slice(*VALUE_ATTRIBUTES) == stored_figures

        @revalued = true
        value = stake.share_value(attributes[:currency].presence || @account&.currency || Current.family.currency)
        attributes[:balance] = value.to_s if value
      end
    end

    # As they were when the request came in; the update changes the record.
    def stored_figures
      @stored_figures ||= @account.company_stake.slice(*VALUE_ATTRIBUTES)
    end

    # Keeps what the value was based on next to it in the account's history. A
    # note the user wrote stays.
    def note_valuation(replacing: nil)
      entry = @account.entries.valuations.find_by(date: Date.current)
      return unless entry&.entryable&.reconciliation? && (entry.notes.blank? || entry.notes == replacing)

      entry.update!(notes: valuation_note)
    end

    def valuation_note
      stake = @account.company_stake
      return nil unless stake.share_value(@account.currency)

      t("company_stakes.valuation_note",
        value: Money.new(stake.company_value, @account.currency).format,
        shares: helpers.company_shares_label(stake))
    end
end
