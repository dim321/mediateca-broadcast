# frozen_string_literal: true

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
class StationPackageSnapshot < ApplicationRecord
  API_VERSIONS = %w[v2 v3].freeze
  ETAG_FORMAT = /\A[0-9a-f]{64}\z/

  belongs_to :station, inverse_of: :package_snapshots

  validates :api_version, inclusion: { in: API_VERSIONS }
  validates :validity_key, presence: true
  validates :etag, presence: true, format: { with: ETAG_FORMAT }
  validates :payload, presence: true
end
