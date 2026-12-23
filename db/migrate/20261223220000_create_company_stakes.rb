class CreateCompanyStakes < ActiveRecord::Migration[8.1]
  def change
    create_table :company_stakes, id: :uuid do |t|
      t.decimal :company_value, precision: 19, scale: 4
      t.decimal :own_shares, precision: 19, scale: 4
      t.decimal :total_shares, precision: 19, scale: 4
      t.string :subtype
      t.jsonb :locked_attributes, default: {}
      t.timestamps
    end
  end
end
