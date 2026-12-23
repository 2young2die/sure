class AccountShare < ApplicationRecord
  belongs_to :account
  belongs_to :user

  # The account counts in the member's income and spending totals, but neither
  # the account nor its entries are visible to them. Every access scope treats
  # such a share as no share; only Account.counted_in_totals_for includes it.
  TOTALS_ONLY = "totals_only".freeze
  PERMISSIONS = [ "full_control", "read_write", "read_only", TOTALS_ONLY ].freeze
  # Share tiers that may annotate (category, tags, notes, merchant); owners
  # always can. Single source for the per-account check and bulk scopes.
  ANNOTATE_PERMISSIONS = %w[full_control read_write].freeze
  # Fields those annotate-only tiers may change: notes on the entry, and
  # category, merchant and tags on its transaction. Single-entry edits and
  # bulk edits both filter through these lists.
  ANNOTATE_ENTRY_ATTRIBUTES = %i[notes].freeze
  ANNOTATE_TRANSACTION_ATTRIBUTES = %i[category_id merchant_id tag_ids].freeze

  # The member can't open the account, so they could never switch it back on.
  before_validation -> { self.include_in_finances = true }, if: :totals_only?

  validates :permission, inclusion: { in: PERMISSIONS }
  validates :user_id, uniqueness: { scope: :account_id }
  validate :cannot_share_with_owner
  validate :user_in_same_family

  scope :granting_access, -> { where.not(permission: TOTALS_ONLY) }
  scope :with_permission, ->(permission) { where(permission: permission) }

  def full_control?
    permission == "full_control"
  end

  def read_write?
    permission == "read_write"
  end

  def read_only?
    permission == "read_only"
  end

  def totals_only?
    permission == TOTALS_ONLY
  end

  def can_annotate?
    permission.in?(ANNOTATE_PERMISSIONS)
  end

  def can_edit?
    full_control?
  end

  private

    def cannot_share_with_owner
      if account && user && account.owner_id == user_id
        errors.add(:user, "is already the owner of this account")
      end
    end

    def user_in_same_family
      if account && user && user.family_id != account.family_id
        errors.add(:user, "must be in the same family")
      end
    end
end
