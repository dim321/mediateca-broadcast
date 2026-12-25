# frozen_string_literal: true

require "rails_helper"

RSpec.describe Agent::ScreenTimelines do
  include ActiveSupport::Testing::TimeHelpers

  around do |example|
    travel_to(wiring_time, &example)
  end

  it "hashes the delivery slots a wired screen will actually show" do
    station = wiring_station
    screen = wired_screen(station, ip: "192.168.33.182")
    asset = create(:media_asset, :ready, :with_png_file)
    cover_horizon_with_slot(station, screen, asset:)

    result = described_class.call(station:)

    expect(result.complete).to be(true)
    expect(result.digests_by_screen_id.keys).to eq([ screen.id ])
    expect(result.digests_by_screen_id[screen.id]).to eq(
      Digest::SHA256.hexdigest(JSON.generate(expected_slots(asset)))
    )
  end

  it "ignores screens that are not on the network and items without a delivery attachment" do
    station = wiring_station
    wired = wired_screen(station, ip: "192.168.33.182")
    create(:screen, station:, network_registered: false, ip_address: "192.168.33.183")
    png = create(:media_asset, :ready, :with_png_file)
    video = create(:media_asset, :ready, :with_mp4_file)
    playlists = cover_horizon_with_slot(station, wired, asset: png)
    playlists.each do |playlist|
      add_slot(playlist, wired, asset: video, offset_seconds: 30)
    end

    result = described_class.call(station:)

    expect(result.digests_by_screen_id.keys).to eq([ wired.id ])
    expect(result.digests_by_screen_id[wired.id]).to eq(
      Digest::SHA256.hexdigest(JSON.generate(expected_slots(png)))
    )
  end

  it "returns no digest for an empty timeline and reports an incomplete horizon" do
    station = wiring_station
    screen = wired_screen(station, ip: "192.168.33.182")
    horizon_playlist(station, HORIZON_DAY)

    result = described_class.call(station:)

    expect(result.complete).to be(false)
    expect(result.digests_by_screen_id).to eq({})
    expect(screen).to be_persisted
  end

  it "hashes millisecond starts_at when the playlist item has offset_ms" do
    station = wiring_station
    screen = wired_screen(station, ip: "192.168.33.182")
    asset = create(:media_asset, :ready, :with_png_file)
    playlists = cover_horizon_with_slot(station, screen, asset:)
    playlists.each do |playlist|
      playlist.items.first.update!(offset_ms: 10_040, duration_ms: 10_040, offset_seconds: 10, duration_seconds: 10)
    end

    result = described_class.call(station:)
    slots = [ HORIZON_DAY, HORIZON_DAY + 1 ].map do |date|
      {
        for_date: date.iso8601,
        offset_seconds: 10,
        offset_ms: 10_040,
        starts_at: (Time.utc(date.year, date.month, date.day, 2, 0, 0) + Rational(10_040, 1000)).iso8601(3),
        duration_seconds: 10,
        duration_ms: 10_040,
        media_id: asset.id
      }
    end

    expect(result.digests_by_screen_id[screen.id]).to eq(Digest::SHA256.hexdigest(JSON.generate(slots)))
  end

  it "omits items without a delivery attachment from the stored slot map" do
    station = wiring_station
    screen = wired_screen(station, ip: "192.168.33.182")
    png = create(:media_asset, :ready, :with_png_file)
    video = create(:media_asset, :ready, :with_mp4_file)
    playlist = horizon_playlist(station, HORIZON_DAY)
    add_slot(playlist, screen, asset: png)
    add_slot(playlist, screen, asset: video, offset_seconds: 30)
    video.broadcast_file.purge

    slots = described_class.slots_by_screen_id(playlist.reload)

    expect(slots.fetch(screen.id.to_s).map { |slot| slot[:media_id] || slot["media_id"] }).to eq([ png.id ])
  end

  it "stitches stored horizon slots into the same digest as a live walk" do
    station = wiring_station
    screen = wired_screen(station, ip: "192.168.33.182")
    asset = create(:media_asset, :ready, :with_png_file)
    playlists = cover_horizon_with_slot(station, screen, asset:)
    playlists.each do |playlist|
      playlist.update!(timeline_slots: described_class.slots_by_screen_id(playlist))
    end

    live = described_class.call(station:)
    stored = described_class.digests_from_stored_slots(station:)

    expect(stored.complete).to be(true)
    expect(stored.digests_by_screen_id).to eq(live.digests_by_screen_id)
  end

  it "uses a null starts_at when the playlist has no broadcast-day anchor" do
    station = wiring_station
    screen = wired_screen(station, ip: "192.168.33.182")
    asset = create(:media_asset, :ready, :with_png_file)
    playlist = create(:playlist, station:, for_date: HORIZON_DAY, broadcast_day_starts_at: nil)
    create(:playlist, station:, for_date: HORIZON_DAY + 1, broadcast_day_starts_at: nil)
    add_slot(playlist, screen, asset:)

    result = described_class.call(station:)
    slots = expected_slots(asset)
    slots.first[:starts_at] = nil
    slots.slice!(1, 1)

    expect(result.digests_by_screen_id[screen.id]).to eq(Digest::SHA256.hexdigest(JSON.generate(slots)))
  end

  def expected_slots(asset)
    [ HORIZON_DAY, HORIZON_DAY + 1 ].map do |date|
      {
        for_date: date.iso8601,
        offset_seconds: 0,
        starts_at: Time.utc(date.year, date.month, date.day, 2, 0, 0).iso8601,
        duration_seconds: 10,
        media_id: asset.id
      }
    end
  end
end
