# frozen_string_literal: true

class AddP2TelemetryFields < ActiveRecord::Migration[8.1]
  def change
    change_table :station_telemetry_snapshots, bulk: true do |t|
      t.string :agent_version
      t.string :broadcast_error
      t.bigint :disk_free_bytes
      t.integer :cache_ready_count
      t.integer :cache_wanted_count
    end

    change_table :screen_telemetry_snapshots, bulk: true do |t|
      t.integer :buffer_ms
      t.string :device_kind
    end

    add_column :screens, :device_kind, :string

    add_check_constraint :screens,
      "device_kind IS NULL OR device_kind IN ('tv', 'mediabox')",
      name: "screens_device_kind_tv_or_mediabox"

    add_check_constraint :screen_telemetry_snapshots,
      "device_kind IS NULL OR device_kind IN ('tv', 'mediabox')",
      name: "screen_telemetry_snapshots_device_kind_tv_or_mediabox"
  end
end
