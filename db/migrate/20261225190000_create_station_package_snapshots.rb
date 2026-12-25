# frozen_string_literal: true

class CreateStationPackageSnapshots < ActiveRecord::Migration[8.1]
  def change
    create_table :station_package_snapshots do |t|
      t.references :station, null: false, foreign_key: { on_delete: :cascade }
      t.string :api_version, null: false
      t.text :validity_key, null: false
      t.string :etag, null: false, limit: 64
      t.jsonb :payload, null: false

      t.timestamps
    end

    add_index :station_package_snapshots, [ :station_id, :api_version ], unique: true
    add_check_constraint :station_package_snapshots,
      "api_version IN ('v2', 'v3')",
      name: "station_package_snapshots_api_version_allowed"
    add_check_constraint :station_package_snapshots,
      "etag ~ '^[0-9a-f]{64}$'",
      name: "station_package_snapshots_etag_sha256"
  end
end
