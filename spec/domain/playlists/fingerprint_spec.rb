# frozen_string_literal: true

require "rails_helper"

RSpec.describe Playlists::Fingerprint do
  it "is stable for the same inputs and changes when the portrait changes" do
    station = create_playlist_station!
    filler = create_clip_rotation!(organization: create(:organization, :client))
    portrait = create_cyclic_portrait!(station, filler_rotation: filler)

    first = described_class.call(station: station, for_date: PlaylistGeneration::WEDNESDAY)
    second = described_class.call(station: station.reload, for_date: PlaylistGeneration::WEDNESDAY)

    portrait.update!(name: "Night grid")
    changed = described_class.call(station: station.reload, for_date: PlaylistGeneration::WEDNESDAY)

    expect(first).to eq(second)
    expect(first).to match(/\A[0-9a-f]{64}\z/)
    expect(changed).not_to eq(first)
  end

  it "changes when block frequencies change" do
    station = create_playlist_station!
    filler = create_clip_rotation!(organization: create(:organization, :client))
    portrait = create_cyclic_portrait!(station, filler_rotation: filler, frequencies: [ 4 ])
    first = described_class.call(station: station, for_date: PlaylistGeneration::WEDNESDAY)

    portrait.update!(block_frequencies_per_hour: [ 4, 6 ])
    changed = described_class.call(station: station.reload, for_date: PlaylistGeneration::WEDNESDAY)

    expect(changed).not_to eq(first)
  end

  it "changes when measured duration_ms is written so generate persists a new current version" do
    station = create_playlist_station!
    screen = create(:screen, station: station)
    org = create(:organization, :client)
    filler = create(:rotation, organization: org)
    video = create(
      :media_asset, :ready, :content_validated, :with_mp4_file, :with_broadcast_ts,
      organization: org, duration_seconds: 10
    )
    create(:rotation_item, rotation: filler, media_asset: video, display_duration_seconds: 10)
    create_cyclic_portrait!(station, filler_rotation: filler)
    create(:screen, station: station) unless station.screens.exists?

    first = Playlists::GenerateForDate.call(station: station, for_date: PlaylistGeneration::WEDNESDAY).playlist
    first_fingerprint = first.fingerprint

    video.update!(duration_ms: 10_040)
    changed = described_class.call(station: station.reload, for_date: PlaylistGeneration::WEDNESDAY)
    rebuilt = Playlists::GenerateForDate.call(station: station, for_date: PlaylistGeneration::WEDNESDAY).playlist

    expect(changed).not_to eq(first_fingerprint)
    expect(rebuilt.id).not_to eq(first.id)
    expect(rebuilt).to be_current
    expect(rebuilt.version).to eq(first.version + 1)
    expect(item_screen_ids(rebuilt.items.find(&:filler?))).to include(screen.id)
  end

  it "changes when integer duration_seconds changes while duration_ms is still nil" do
    station = create_playlist_station!
    create(:screen, station: station)
    org = create(:organization, :client)
    filler = create(:rotation, organization: org)
    video = create(
      :media_asset, :ready, :content_validated, :with_mp4_file, :with_broadcast_ts,
      organization: org, duration_seconds: 10
    )
    create(:rotation_item, rotation: filler, media_asset: video, display_duration_seconds: 10)
    create_cyclic_portrait!(station, filler_rotation: filler)

    first = described_class.call(station: station, for_date: PlaylistGeneration::WEDNESDAY)
    video.update!(duration_seconds: 12)
    changed = described_class.call(station: station.reload, for_date: PlaylistGeneration::WEDNESDAY)

    expect(changed).not_to eq(first)
  end
end
