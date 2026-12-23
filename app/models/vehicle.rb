class Vehicle < ApplicationRecord
  include Accountable, PurchaseAnchored

  attribute :mileage_unit, :string, default: "mi"

  def mileage
    Measurement.new(mileage_value, mileage_unit) if mileage_value.present?
  end

  class << self
    def color
      "#F23E94"
    end

    def icon
      "car-front"
    end

    def classification
      "asset"
    end
  end
end
