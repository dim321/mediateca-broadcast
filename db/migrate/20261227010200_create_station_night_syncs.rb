# frozen_string_literal: true

class CreateStationNightSyncs < ActiveRecord::Migration[8.1]
  def change
    create_table :station_night_syncs do |t|
      t.references :station, null: false, foreign_key: true
      t.date :local_date, null: false
      t.string :status, null: false, default: "queued"
      t.datetime :issued_at
      t.timestamps
    end
    add_index :station_night_syncs, [ :station_id, :local_date ], unique: true
    add_index :station_night_syncs, :status
  end
end
