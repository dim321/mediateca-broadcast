# frozen_string_literal: true

class AddOrientationAndStripAudioToMediaAssets < ActiveRecord::Migration[8.1]
  def change
    add_column :media_assets, :orientation, :string, null: false, default: "portrait"
    add_column :media_assets, :strip_audio, :boolean, null: false, default: true
  end
end
