# frozen_string_literal: true

class AddPendingStationSyncCommandIndexes < ActiveRecord::Migration[8.1]
  def change
    %w[report_telemetry sync_package flush_play_events].each do |type|
      add_index :agent_commands, :station_id,
        unique: true,
        where: "status = 'pending' AND command_type = '#{type}'",
        name: "index_agent_commands_on_pending_#{type}"
    end
  end
end
