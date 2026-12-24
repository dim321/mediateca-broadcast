# frozen_string_literal: true

class AddMillisecondTimingToPlaylistItems < ActiveRecord::Migration[8.1]
  def change
    add_column :playlist_items, :duration_ms, :integer
    add_column :playlist_items, :offset_ms, :integer
  end
end
