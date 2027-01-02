# frozen_string_literal: true

class AddLastCommandPollAtToStations < ActiveRecord::Migration[8.1]
  def change
    add_column :stations, :last_command_poll_at, :datetime
  end
end
