# frozen_string_literal: true

class AddTimelineSlotsToPlaylists < ActiveRecord::Migration[8.1]
  def change
    add_column :playlists, :timeline_slots, :jsonb
  end
end
