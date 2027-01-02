# frozen_string_literal: true

# == Schema Information
#
# Table name: station_night_syncs
#
#  id         :bigint           not null, primary key
#  issued_at  :datetime
#  local_date :date             not null
#  status     :string           default("queued"), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  station_id :bigint           not null
#
# Indexes
#
#  index_station_night_syncs_on_station_id                 (station_id)
#  index_station_night_syncs_on_station_id_and_local_date  (station_id,local_date) UNIQUE
#  index_station_night_syncs_on_status                     (status)
#
# Foreign Keys
#
#  fk_rails_...  (station_id => stations.id)
#
class StationNightSync < ApplicationRecord
  belongs_to :station, inverse_of: :night_syncs

  enum :status, { queued: "queued", in_flight: "in_flight", done: "done" }, validate: true
end
