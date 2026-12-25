# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: station_package_snapshots
#
#  id           :bigint           not null, primary key
#  api_version  :string           not null
#  etag         :string(64)       not null
#  payload      :jsonb            not null
#  validity_key :text             not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  station_id   :bigint           not null
#
# Indexes
#
#  index_station_package_snapshots_on_station_id                  (station_id)
#  index_station_package_snapshots_on_station_id_and_api_version  (station_id,api_version) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (station_id => stations.id) ON DELETE => cascade
#
RSpec.describe StationPackageSnapshot, type: :model do
  it "stores one unclipped snapshot per station and agent API version" do
    snapshot = described_class.create!(
      station: create(:station),
      api_version: "v2",
      validity_key: "abc",
      etag: "a" * 64,
      payload: { "entries_json" => "[]" }
    )

    expect(snapshot).to be_persisted
    expect(snapshot.api_version).to eq("v2")
  end

  it "rejects v1 and a second snapshot for the same station and version" do
    station = create(:station)
    described_class.create!(
      station: station,
      api_version: "v2",
      validity_key: "abc",
      etag: "a" * 64,
      payload: { "entries_json" => "[]" }
    )

    expect {
      described_class.create!(
        station: station,
        api_version: "v1",
        validity_key: "abc",
        etag: "b" * 64,
        payload: { "entries_json" => "[]" }
      )
    }.to raise_error(ActiveRecord::RecordInvalid)

    expect {
      described_class.create!(
        station: station,
        api_version: "v2",
        validity_key: "def",
        etag: "c" * 64,
        payload: { "entries_json" => "[]" }
      )
    }.to raise_error(ActiveRecord::RecordNotUnique)
  end
end
