# frozen_string_literal: true

class AddDurationMsToMediaAssets < ActiveRecord::Migration[8.1]
  def change
    add_column :media_assets, :duration_ms, :integer
  end
end
