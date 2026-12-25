# frozen_string_literal: true

require "rails_helper"
require "zlib"

RSpec.describe Playlists::PackageV3FromPlaylists do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers
  include StationS3Helpers

  around do |example|
    travel_to(Time.utc(2026, 9, 2, 2, 0, 5), &example)
  end

  def station_with_screen(cache_hours: 24)
    location = create(:location, time_zone: "UTC")
    station = create(:station, location: location, offline_cache_hours: cache_hours)
    screen = create(:screen, station: station)
    [ station, screen ]
  end

  def add_playlist_item(playlist, screen, position:, offset_seconds:, asset:, duration_seconds: 10,
    duration_ms: nil, offset_ms: nil)
    create(
      :playlist_item,
      playlist: playlist,
      media_asset: asset,
      position: position,
      offset_seconds: offset_seconds,
      duration_seconds: duration_seconds,
      duration_ms: duration_ms,
      offset_ms: offset_ms,
      source_kind: "filler"
    ).tap do |item|
      item.screens = [ screen ]
      item.save!
    end
  end

  def create_day_playlist(station, screen, for_date:, offset_seconds:, asset:, duration_seconds: 10,
    duration_ms: nil, offset_ms: nil, broadcast_day_starts_at: :default)
    anchor = if broadcast_day_starts_at == :default
      Time.utc(for_date.year, for_date.month, for_date.day, 2, 0, 0)
    else
      broadcast_day_starts_at
    end
    playlist = create(
      :playlist,
      station: station,
      for_date: for_date,
      broadcast_day_starts_at: anchor,
      generated_at: Time.current
    )
    add_playlist_item(
      playlist,
      screen,
      position: 1,
      offset_seconds: offset_seconds,
      asset: asset,
      duration_seconds: duration_seconds,
      duration_ms: duration_ms,
      offset_ms: offset_ms
    )
    playlist
  end

  def fill_horizon(station, screen, asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)
  end

  it "lists shared media once and points entries at media_id" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    add_playlist_item(today, screen, position: 2, offset_seconds: 10, asset: asset)
    fill_horizon(station, screen, asset)

    package = described_class.call(station: station)

    expect(package[:catalog].map { |row| row[:id] }).to eq([ asset.id ])
    expect(package[:entries].map { |entry| entry[:media_id] }).to eq([ asset.id, asset.id, asset.id ])
    expect(package[:entries]).to all(satisfy { |entry| !entry.key?(:media) })
    expect(package).not_to have_key(:screen_map)
    expect(package).not_to have_key(:schema_version)
    expect(package[:etag]).to eq(package[:version])
  end

  it "includes duration_ms and offset_ms only when both columns exist" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    today.items.first.update!(duration_ms: 10_040, offset_ms: 0, duration_seconds: 10, offset_seconds: 0)
    fill_horizon(station, screen, asset)

    entry = described_class.call(station: station)[:entries].find { |row| row[:for_date] == "2026-09-02" && row[:position] == 1 }

    expect(entry[:duration_ms]).to eq(10_040)
    expect(entry[:offset_ms]).to eq(0)
    expect(entry[:duration_seconds]).to eq(10)
  end

  it "omits millisecond keys when either ms column is null" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    fill_horizon(station, screen, asset)

    entry = described_class.call(station: station)[:entries].find { |row| row[:for_date] == "2026-09-02" }

    expect(entry).not_to have_key(:duration_ms)
    expect(entry).not_to have_key(:offset_ms)
  end

  it "keeps a started clip, drops a finished clip, and keeps a future clip" do
    station, screen = station_with_screen
    live = create(:media_asset, :ready, :with_png_file)
    finished = create(:media_asset, :ready, :with_png_file)
    future = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(
      station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: live, duration_seconds: 10
    )
    add_playlist_item(today, screen, position: 2, offset_seconds: 0, asset: finished, duration_seconds: 4)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: future)

    package = described_class.call(station: station, now: Time.utc(2026, 9, 2, 2, 0, 5))

    expect(package[:entries].map { |entry| [ entry[:for_date], entry[:position], entry[:media_id] ] }).to eq(
      [
        [ "2026-09-02", 1, live.id ],
        [ "2026-09-03", 1, future.id ]
      ]
    )
    expect(package[:catalog].map { |row| row[:id] }).to eq([ live.id, future.id ].sort)
  end

  it "falls back to duration_seconds when duration_ms is zero" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    today.items.first.update!(duration_ms: 0, offset_ms: 0, duration_seconds: 10, offset_seconds: 0)
    fill_horizon(station, screen, asset)

    package = described_class.call(station: station, now: Time.utc(2026, 9, 2, 2, 0, 5))

    expect(package[:entries].map { |entry| [ entry[:for_date], entry[:position] ] }).to include([ "2026-09-02", 1 ])
  end

  it "keeps a millisecond clip after duration_seconds ends and drops it at the millisecond end" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    today.items.first.update!(duration_ms: 10_040, offset_ms: 0, duration_seconds: 10, offset_seconds: 0)
    fill_horizon(station, screen, asset)

    kept = described_class.call(station: station, now: Time.utc(2026, 9, 2, 2, 0, Rational(10_020, 1000)))
    dropped = described_class.call(station: station, now: Time.utc(2026, 9, 2, 2, 0, Rational(10_040, 1000)))

    expect(kept[:entries].map { |entry| [ entry[:for_date], entry[:position] ] }).to include([ "2026-09-02", 1 ])
    expect(dropped[:entries].map { |entry| entry[:for_date] }).to eq([ "2026-09-03" ])
  end

  it "omits a position whose starts_at is missing" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(
      station, screen,
      for_date: Date.new(2026, 9, 2),
      offset_seconds: 0,
      asset: asset,
      broadcast_day_starts_at: nil
    )
    fill_horizon(station, screen, asset)

    package = described_class.call(station: station)

    expect(package[:entries].map { |entry| entry[:for_date] }).to eq([ "2026-09-03" ])
  end

  it "omits an item without a delivery attachment" do
    station, screen = station_with_screen
    kept = create(:media_asset, :ready, :with_png_file)
    skipped = create(:media_asset, :ready, :with_mp4_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: kept)
    add_playlist_item(today, screen, position: 2, offset_seconds: 20, asset: skipped)
    fill_horizon(station, screen, kept)

    package = described_class.call(station: station)

    expect(package[:entries].map { |entry| entry[:media_id] }.uniq).to eq([ kept.id ])
  end

  it "returns empty catalog and entries for a closed-day playlist without generating" do
    station, = station_with_screen
    create(:playlist, station: station, for_date: Date.new(2026, 9, 2), generated_at: Time.current)
    create(:playlist, station: station, for_date: Date.new(2026, 9, 3), generated_at: Time.current)
    allow(Playlists::GenerateForDate).to receive(:call)

    package = described_class.call(station: station)

    expect(package[:catalog]).to eq([])
    expect(package[:entries]).to eq([])
    expect(Playlists::GenerateForDate).not_to have_received(:call)
  end

  it "enqueues generate for a missing horizon date" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)

    expect { described_class.call(station: station) }
      .to have_enqueued_job(Playlists::GenerateForDateJob).exactly(:once).with(station.id, "2026-09-03")
  end

  it "keeps the etag when now moves past a clip end and changes it when the catalog URL changes" do
    station, screen = station_with_screen
    today_asset = create(:media_asset, :ready, :with_png_file)
    tomorrow_asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(
      station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: today_asset, duration_seconds: 10
    )
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: tomorrow_asset)

    first = described_class.call(station: station, now: Time.utc(2026, 9, 2, 2, 0, 5))
    second = described_class.call(station: station, now: Time.utc(2026, 9, 2, 2, 0, 11))

    expect(first[:catalog].map { |row| row[:id] }).to eq([ today_asset.id, tomorrow_asset.id ].sort)
    expect(second[:etag]).to eq(first[:etag])
    expect(second[:entries].map { |entry| entry[:for_date] }).to eq([ "2026-09-03" ])
    expect(second[:catalog].map { |row| row[:id] }).to eq([ tomorrow_asset.id ])

    allow(Agent::BroadcastMediaUrl).to receive(:call).and_return("https://example.test/rolled")
    rolled = described_class.call(station: station, now: Time.utc(2026, 9, 2, 2, 0, 11))

    expect(rolled[:etag]).not_to eq(first[:etag])
  end

  it "keeps every remaining media_id in the catalog" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    fill_horizon(station, screen, asset)

    package = described_class.call(station: station)
    catalog_ids = package[:catalog].map { |row| row[:id] }

    expect(package[:entries].map { |entry| entry[:media_id] }.uniq - catalog_ids).to eq([])
    expect(package[:catalog]).to all(include(:url, :mime_type))
    expect(package[:catalog].map { |row| row[:url] }).to all(be_present)
    expect(package[:catalog].map { |row| row[:mime_type] }).to all(be_present)
  end

  it "shrinks repeated URL bytes and does not grow the gzipped body versus v2" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(
      station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset, duration_seconds: 3600
    )
    19.times do |index|
      add_playlist_item(
        today, screen, position: index + 2, offset_seconds: index + 1, asset: asset, duration_seconds: 3600
      )
    end
    create_day_playlist(
      station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset, duration_seconds: 3600
    )

    v2 = Playlists::PackageFromPlaylists.call(station: station)
    v3 = described_class.call(station: station)
    v2_url_bytes = v2[:entries].sum { |entry| entry[:media][:url].bytesize }
    v3_url_bytes = v3[:catalog].sum { |row| row[:url].bytesize }
    v2_gz = gzip_bytes(Playlists::PackageFromPlaylists.call_serialized(station: station).body)
    v3_gz = gzip_bytes(described_class.call_serialized(station: station).body)

    expect(v3[:etag]).to eq(v3[:version])
    expect(Playlists::PackageFromPlaylists.call(station: station)[:etag]).to eq(v2[:etag])
    expect(v3_url_bytes).to be < v2_url_bytes
    expect(v3_gz.bytesize).to be <= v2_gz.bytesize
  end

  def gzip_bytes(body)
    io = StringIO.new
    writer = Zlib::GzipWriter.new(io)
    writer.write(body)
    writer.close
    io.string
  end
end
