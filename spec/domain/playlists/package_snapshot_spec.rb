# frozen_string_literal: true

require "rails_helper"

RSpec.describe Playlists::PackageSnapshot do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  around do |example|
    travel_to(Time.utc(2026, 9, 2, 18, 0, 0), &example)
  end

  def station_with_screen(time_zone: "UTC", cache_hours: 24)
    location = create(:location, time_zone: time_zone)
    station = create(:station, location: location, offline_cache_hours: cache_hours)
    screen = create(:screen, station: station)
    [ station, screen ]
  end

  def add_playlist_item(playlist, screen, position:, asset:, offset_seconds: 0)
    create(
      :playlist_item,
      playlist: playlist,
      media_asset: asset,
      position: position,
      offset_seconds: offset_seconds,
      duration_seconds: 10,
      source_kind: "filler"
    ).tap do |item|
      item.screens = [ screen ]
      item.save!
    end
  end

  def create_day_playlist(station, screen, for_date:, asset:, fingerprint: "ready")
    playlist = create(
      :playlist,
      station: station,
      for_date: for_date,
      fingerprint: fingerprint,
      broadcast_day_starts_at: Time.utc(for_date.year, for_date.month, for_date.day, 2, 0, 0),
      generated_at: Time.current
    )
    add_playlist_item(playlist, screen, position: 1, asset: asset) if asset
    playlist
  end

  def complete_horizon!(station, screen, today_asset:, tomorrow_asset:)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: today_asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: tomorrow_asset)
  end

  def sql_during
    statements = []
    callback = lambda { |*, payload| statements << payload[:sql] }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    statements
  end

  it "builds a snapshot on the first fetch and skips the live builder on the second" do
    station, screen = station_with_screen
    complete_horizon!(
      station,
      screen,
      today_asset: create(:media_asset, :ready, :with_png_file),
      tomorrow_asset: create(:media_asset, :ready, :with_png_file)
    )
    allow(Playlists::PackageFromPlaylists).to receive(:call_serialized).and_call_original

    first = described_class.call(station: station, api_version: "v2")
    second = described_class.call(station: station, api_version: "v2")

    expect(StationPackageSnapshot.where(station: station, api_version: "v2").count).to eq(1)
    expect(second.etag).to eq(first.etag)
    expect(Playlists::PackageFromPlaylists).to have_received(:call_serialized).once
  end

  it "stores a v2 etag equal to the SHA-256 of the live entries bytes" do
    station, screen = station_with_screen
    complete_horizon!(
      station,
      screen,
      today_asset: create(:media_asset, :ready, :with_png_file),
      tomorrow_asset: create(:media_asset, :ready, :with_png_file)
    )
    live = Playlists::PackageFromPlaylists.call_serialized(station: station)

    snapshot = described_class.call(station: station, api_version: "v2")

    expect(snapshot.etag).to eq(live.etag)
    expect(snapshot.etag).to eq(Digest::SHA256.hexdigest(snapshot.payload.fetch("entries_json")))
    expect(JSON.parse(snapshot.payload.fetch("entries_json"))).to eq(JSON.parse(live.body).fetch("entries"))
  end

  it "stores a v3 etag equal to the unclipped live digest" do
    station, screen = station_with_screen
    complete_horizon!(
      station,
      screen,
      today_asset: create(:media_asset, :ready, :with_png_file),
      tomorrow_asset: create(:media_asset, :ready, :with_png_file)
    )
    live = Playlists::PackageV3FromPlaylists.call_serialized(station: station)

    snapshot = described_class.call(station: station, api_version: "v3")

    expect(snapshot.etag).to eq(live.etag)
    expect(snapshot.payload.fetch("entries")).to be_present
    expect(snapshot.payload.fetch("catalog")).to be_present
  end

  it "invalidates the snapshot when the current playlist id changes" do
    station, screen = station_with_screen
    today = create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 2),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 3),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    first = described_class.call(station: station, api_version: "v2")
    today.update_columns(status: "superseded")
    replacement = create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 2),
      asset: create(:media_asset, :ready, :with_png_file)
    )

    expect(described_class.validity(station: station, api_version: "v2")).to be_nil
    second = described_class.call(station: station, api_version: "v2")

    expect(second.etag).not_to eq(first.etag)
    expect(StationPackageSnapshot.find_by!(station: station, api_version: "v2").validity_key)
      .to include(replacement.id.to_s)
  end

  it "invalidates the snapshot after location-TZ midnight without regen" do
    station, screen = station_with_screen(time_zone: "Asia/Krasnoyarsk")
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 3),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 4),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    described_class.call(station: station, api_version: "v2")

    travel_to(Time.find_zone!("Asia/Krasnoyarsk").local(2026, 9, 4, 0, 0, 1))

    expect(described_class.validity(station: station, api_version: "v2")).to be_nil
  end

  it "invalidates the snapshot when the 24h UTC signing bucket rolls" do
    station, screen = station_with_screen(time_zone: "Asia/Krasnoyarsk")
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 3),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 4),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    described_class.call(station: station, api_version: "v2")

    travel_to(Time.utc(2026, 9, 3, 0, 0, 0))

    expect(described_class.validity(station: station, api_version: "v2")).to be_nil
  end

  it "enqueues regen for a missing horizon date and does not generate inline" do
    station, screen = station_with_screen
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 2),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    allow(Playlists::GenerateForDate).to receive(:call)

    expect {
      described_class.call(station: station, api_version: "v2")
    }.to have_enqueued_job(Playlists::GenerateForDateJob).with(station.id, "2026-09-03").at_least(:once)

    expect(Playlists::GenerateForDate).not_to have_received(:call)
    expect(StationPackageSnapshot.find_by!(station: station, api_version: "v2").validity_key)
      .to include("missing")
  end

  it "does not treat a closed-day current playlist with no items as a miss" do
    station, screen = station_with_screen
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: nil)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: nil)

    expect {
      described_class.call(station: station, api_version: "v2")
    }.not_to have_enqueued_job(Playlists::GenerateForDateJob)
  end

  it "rebuilds from remaining items after an on-air media destroy" do
    station, screen = station_with_screen
    gone = create(:media_asset, :ready, :with_png_file)
    kept = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: gone)
    add_playlist_item(today, screen, position: 2, asset: kept, offset_seconds: 20)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: kept)
    described_class.call(station: station, api_version: "v2")

    gone.destroy!
    live = Playlists::PackageFromPlaylists.call_serialized(station: station)
    snapshot = described_class.call(station: station, api_version: "v2")

    expect(today.reload.fingerprint).to be_nil
    expect(snapshot.etag).to eq(live.etag)
    expect(snapshot.payload.fetch("entries").map { |entry| entry.dig("media", "id") }).to eq([ kept.id, kept.id ])
  end

  it "invalidates the snapshot after DestroyScreen and omits the deleted screen" do
    station, first = station_with_screen
    second = create(:screen, station: station, network_registered: false)
    today_asset = create(:media_asset, :ready, :with_png_file)
    tomorrow_asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, first, for_date: Date.new(2026, 9, 2), asset: today_asset)
    today.items.first.screens = [ first, second ]
    today.items.first.save!
    create_day_playlist(station, first, for_date: Date.new(2026, 9, 3), asset: tomorrow_asset)
    described_class.call(station: station, api_version: "v2")

    Fleet::DestroyScreen.call(screen: second)
    live = Playlists::PackageFromPlaylists.call_serialized(station: station)
    snapshot = described_class.call(station: station, api_version: "v2")

    expect(today.reload.fingerprint).to be_nil
    expect(snapshot.etag).to eq(live.etag)
    expect(snapshot.payload.fetch("entries").first.fetch("screen_ids")).to eq([ first.id ])
  end

  it "refuses a cached snapshot when a current playlist is dirtied after the horizon read" do
    station, screen = station_with_screen
    today = create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 2),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 3),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    described_class.call(station: station, api_version: "v2")

    horizon_loaded = false
    allow_any_instance_of(described_class).to receive(:current_playlists).and_wrap_original do |method|
      playlists = method.call
      unless horizon_loaded
        horizon_loaded = true
        Playlist.dirty_current!([ today.id ])
      end
      playlists
    end

    expect(described_class.validity(station: station, api_version: "v2")).to be_nil
  end

  it "keeps a matching snapshot when fingerprint skip leaves the current row" do
    station, screen = station_with_screen
    create_playlist_station_hours = { "wed" => [ { "start" => "09:00", "end" => "21:00" } ] }
    station.location.update!(operating_hours: create_playlist_station_hours)
    create(:broadcast_portrait, :for_screen, screen: screen)
    today = create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 2),
      asset: create(:media_asset, :ready, :with_png_file),
      fingerprint: Playlists::Fingerprint.call(station: station, for_date: Date.new(2026, 9, 2))
    )
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 3),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    first = described_class.call(station: station, api_version: "v2")

    result = Playlists::GenerateForDate.call(station: station, for_date: Date.new(2026, 9, 2))
    second = described_class.call(station: station, api_version: "v2")

    expect(result.playlist.id).to eq(today.id)
    expect(second.etag).to eq(first.etag)
    expect(StationPackageSnapshot.where(station: station, api_version: "v2").count).to eq(1)
  end

  it "does not load the payload column when checking validity" do
    station, screen = station_with_screen
    complete_horizon!(
      station,
      screen,
      today_asset: create(:media_asset, :ready, :with_png_file),
      tomorrow_asset: create(:media_asset, :ready, :with_png_file)
    )
    described_class.call(station: station, api_version: "v2")

    sql = sql_during { described_class.validity(station: station, api_version: "v2") }

    expect(sql.grep(/station_package_snapshots/i)).not_to be_empty
    expect(sql.grep(/station_package_snapshots/i).join).not_to match(/payload/i)
  end

  it "does not write a snapshot while GenerateForDate persists" do
    station = create_playlist_station!
    screen = create(:screen, station: station)
    organization = create(:organization)
    filler = create_clip_rotation!(organization: organization)
    create_cyclic_portrait!(station, filler_rotation: filler)
    allow(described_class).to receive(:call)

    expect {
      Playlists::GenerateForDate.call(station: station, for_date: PlaylistGeneration::WEDNESDAY)
    }.not_to change(StationPackageSnapshot, :count)

    expect(described_class).not_to have_received(:call)
  end

  it "writes one snapshot when two misses of the same station and version race", :concurrency do
    station, screen = station_with_screen
    complete_horizon!(
      station,
      screen,
      today_asset: create(:media_asset, :ready, :with_png_file),
      tomorrow_asset: create(:media_asset, :ready, :with_png_file)
    )
    allow(Playlists::PackageFromPlaylists).to receive(:call_serialized).and_wrap_original do |method, **kwargs|
      sleep 0.2
      method.call(**kwargs)
    end

    outcomes = map_barrier([ 0, 1 ]) do
      described_class.call(station: station, api_version: "v2").etag
    end

    expect(outcomes.map(&:first)).to eq(%i[ok ok])
    expect(StationPackageSnapshot.where(station: station, api_version: "v2").count).to eq(1)
    expect(outcomes.map(&:last).uniq.size).to eq(1)
    expect(Playlists::PackageFromPlaylists).to have_received(:call_serialized).once
  end

  it "does not publish a snapshot whose validity key changed during the live build" do
    station, screen = station_with_screen
    today = create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 2),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    create_day_playlist(
      station,
      screen,
      for_date: Date.new(2026, 9, 3),
      asset: create(:media_asset, :ready, :with_png_file)
    )
    allow(Playlists::PackageFromPlaylists).to receive(:call_serialized).and_wrap_original do |method, **kwargs|
      today.update_columns(fingerprint: nil)
      method.call(**kwargs)
    end

    described_class.call(station: station, api_version: "v2")
    stored = StationPackageSnapshot.find_by(station: station, api_version: "v2")

    expect(stored&.validity_key.to_s).not_to include("\"fingerprint\":\"ready\"")
  end
end
