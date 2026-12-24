# frozen_string_literal: true

require "rails_helper"

RSpec.describe Playlists::PackageFromPlaylists do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers
  include StationS3Helpers

  around do |example|
    travel_to(Time.utc(2026, 9, 2, 18, 0, 0), &example)
  end

  def station_with_screen(cache_hours: 24)
    location = create(:location, time_zone: "UTC")
    station = create(:station, location: location, offline_cache_hours: cache_hours)
    screen = create(:screen, station: station)
    [ station, screen ]
  end

  def add_playlist_item(playlist, screen, position:, offset_seconds:, asset:, source_kind: "filler", media_plan: nil,
    duration_seconds: 10, duration_ms: nil, offset_ms: nil)
    create(
      :playlist_item,
      playlist: playlist,
      media_asset: asset,
      position: position,
      offset_seconds: offset_seconds,
      duration_seconds: duration_seconds,
      duration_ms: duration_ms,
      offset_ms: offset_ms,
      source_kind: source_kind,
      media_plan: media_plan
    ).tap do |item|
      item.screens = [ screen ]
      item.save!
    end
  end

  def create_day_playlist(station, screen, for_date:, offset_seconds:, asset:, source_kind: "filler", media_plan: nil)
    anchor = Time.utc(for_date.year, for_date.month, for_date.day, 2, 0, 0)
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
      source_kind: source_kind,
      media_plan: media_plan
    )
    playlist
  end

  it "stitches current playlists whose days overlap the offline cache horizon (AE9)" do
    station, screen = station_with_screen
    today_asset = create(:media_asset, :ready, :with_png_file)
    tomorrow_asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: today_asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: tomorrow_asset)

    package = described_class.call(station: station)

    expect(package[:entries].map { |entry| entry[:media][:id] }).to eq([ today_asset.id, tomorrow_asset.id ])
    expect(package[:entries].map { |entry| entry[:for_date] }).to eq([ "2026-09-02", "2026-09-03" ])
    expect(package[:screen_map]).to eq(screen.id.to_s => [ 0, 1 ])
    expect(package[:etag]).to eq(package[:version])
    expect(package).not_to have_key(:items)
  end

  it "returns empty entries without generating when no current playlist exists (AE10)" do
    station, = station_with_screen
    allow(Playlists::GenerateForDate).to receive(:call)

    package = described_class.call(station: station)

    expect(package[:entries]).to eq([])
    expect(package[:screen_map]).to eq({})
    expect(Playlists::GenerateForDate).not_to have_received(:call)
  end

  it "enqueues generate for missing horizon dates and not for dates that already have a current playlist" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)

    expect { described_class.call(station: station) }
      .to have_enqueued_job(Playlists::GenerateForDateJob).exactly(:once).with(station.id, "2026-09-03")
  end

  it "does not enqueue when every horizon date already has a current playlist" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)

    expect { described_class.call(station: station) }.not_to have_enqueued_job(Playlists::GenerateForDateJob)
  end

  it "keeps etag stable when generated_at is not part of the manifest" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)

    first = described_class.call(station: station, now: Time.utc(2026, 9, 2, 18, 0, 0))
    second = described_class.call(station: station, now: Time.utc(2026, 9, 2, 18, 5, 0))

    expect(first[:etag]).to eq(second[:etag])
    expect(first[:generated_at]).not_to eq(second[:generated_at])
  end

  it "computes starts_at from the broadcast-day anchor plus offset" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 90, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)

    package = described_class.call(station: station)
    today = package[:entries].find { |entry| entry[:for_date] == "2026-09-02" }

    expect(today[:broadcast_day_starts_at]).to eq("2026-09-02T02:00:00Z")
    expect(today[:starts_at]).to eq("2026-09-02T02:01:30Z")
    expect(today[:offset_seconds]).to eq(90)
    expect(today[:source_kind]).to eq("filler")
    expect(today[:media_plan_id]).to be_nil
  end

  it "keeps integer duration_seconds and offset_seconds in the v2 entry (AE3)" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 90, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)

    entry = described_class.call(station: station)[:entries].find { |row| row[:for_date] == "2026-09-02" }

    expect(entry[:duration_seconds]).to be_a(Integer)
    expect(entry[:offset_seconds]).to be_a(Integer)
  end

  it "omits millisecond keys and keeps integer starts_at when ms columns are null" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 90, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)

    today = described_class.call(station: station)[:entries].find { |entry| entry[:for_date] == "2026-09-02" }

    expect(today).not_to have_key(:duration_ms)
    expect(today).not_to have_key(:offset_ms)
    expect(today[:starts_at]).to eq("2026-09-02T02:01:30Z")
  end

  it "includes duration_ms and offset_ms matching the playlist item" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 10, asset: asset)
    today.items.first.update!(duration_ms: 10_040, offset_ms: 10_040, duration_seconds: 10, offset_seconds: 10)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)

    entry = described_class.call(station: station)[:entries].find { |row| row[:for_date] == "2026-09-02" }

    expect(entry[:duration_ms]).to eq(10_040)
    expect(entry[:offset_ms]).to eq(10_040)
    expect(entry[:duration_seconds]).to eq(10)
    expect(entry[:offset_seconds]).to eq(10)
  end

  it "computes starts_at from millisecond offset when offset_ms is present" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 10, asset: asset)
    today.items.first.update!(duration_ms: 10_040, offset_ms: 10_040, duration_seconds: 10, offset_seconds: 10)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)

    entry = described_class.call(station: station)[:entries].find { |row| row[:for_date] == "2026-09-02" }

    expect(entry[:starts_at]).to eq("2026-09-02T02:00:10.040Z")
  end

  it "changes the package etag when duration_ms changes" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    today.items.first.update!(duration_ms: 10_040, offset_ms: 0, duration_seconds: 10, offset_seconds: 0)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)

    before = described_class.call(station: station)[:etag]
    today.items.first.update!(duration_ms: 10_080)
    after = described_class.call(station: station)[:etag]

    expect(after).not_to eq(before)
  end

  it "signs media.url as an absolute station GET when the station endpoint is set" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)
    stub_blob_service(build_station_s3_service)

    url = described_class.call(station: station).dig(:entries, 0, :media, :url)
    uri = URI.parse(url)

    expect(uri.scheme).to eq("http")
    expect(uri.host).to eq("10.11.0.2")
    expect(uri.port).to eq(9000)
    expect(uri.path).to start_with("/media/")
    expect(uri.query).to include("X-Amz-Signature")
    expect(url).not_to include("s3.mediamodus.ru")
  end

  it "keeps the etag stable while the station URL stays in the same signing bucket" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)
    stub_blob_service(build_station_s3_service)
    # The group already freezes time with travel_to. A nested block raises.
    travel_to(Time.utc(2026, 9, 2, 1, 0, 0))
    morning = described_class.call(station: station)
    travel_to(Time.utc(2026, 9, 2, 23, 0, 0))
    evening = described_class.call(station: station)

    expect(evening[:etag]).to eq(morning[:etag])
    expect(evening[:entries].first.dig(:media, :url)).to eq(morning[:entries].first.dig(:media, :url))
  end

  it "memoizes media_url per attachment across repeated entries in a single call" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    add_playlist_item(today, screen, position: 2, offset_seconds: 10, asset: asset)
    add_playlist_item(today, screen, position: 3, offset_seconds: 20, asset: asset)
    tomorrow = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)
    add_playlist_item(tomorrow, screen, position: 2, offset_seconds: 10, asset: asset)
    stub_blob_service(build_station_s3_service)
    allow(Agent::BroadcastMediaUrl).to receive(:call).and_call_original

    package = described_class.call(station: station)

    expect(Agent::BroadcastMediaUrl).to have_received(:call).once
    expect(package[:entries].size).to eq(5)
    expect(package[:entries].map { |entry| entry.dig(:media, :url) }.uniq.size).to eq(1)
  end

  it "does not collide memoized URLs across distinct attachments or blobs" do
    station, screen = station_with_screen
    first_asset = create(:media_asset, :ready, :with_png_file)
    second_asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: first_asset)
    add_playlist_item(today, screen, position: 2, offset_seconds: 10, asset: second_asset)
    tomorrow = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: first_asset)
    add_playlist_item(tomorrow, screen, position: 2, offset_seconds: 10, asset: second_asset)
    stub_blob_service(build_station_s3_service)
    allow(Agent::BroadcastMediaUrl).to receive(:call).and_call_original

    package = described_class.call(station: station)
    urls_by_asset = package[:entries]
      .group_by { |entry| entry.dig(:media, :id) }
      .transform_values { |rows| rows.map { |row| row.dig(:media, :url) }.uniq }

    expect(Agent::BroadcastMediaUrl).to have_received(:call).twice
    expect(urls_by_asset[first_asset.id].size).to eq(1)
    expect(urls_by_asset[second_asset.id].size).to eq(1)
    expect(urls_by_asset[first_asset.id]).not_to eq(urls_by_asset[second_asset.id])
  end

  it "does not collide memoized URLs across distinct variants of the same blob" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    today = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    add_playlist_item(today, screen, position: 2, offset_seconds: 10, asset: asset)
    add_playlist_item(today, screen, position: 3, offset_seconds: 20, asset: asset)
    create(:playlist, station: station, for_date: Date.new(2026, 9, 3), generated_at: Time.current)

    small_variant = asset.file.variant(resize_to_limit: [ 100, 100 ])
    large_variant = asset.file.variant(resize_to_limit: [ 200, 200 ])
    allow_any_instance_of(MediaAsset).to receive(:broadcast_delivery_attachment)
      .and_return(small_variant, large_variant, small_variant)
    allow(Agent::BroadcastMediaUrl).to receive(:call) { |attachment, **| "https://example.test/#{attachment.variation.key}" }

    package = described_class.call(station: station)
    urls = package[:entries].map { |entry| entry.dig(:media, :url) }

    expect(Agent::BroadcastMediaUrl).to have_received(:call).twice
    expect(urls[0]).to eq(urls[2])
    expect(urls[0]).not_to eq(urls[1])
  end

  it "computes fresh media URLs across separate calls when the signing bucket rotates" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 4), offset_seconds: 0, asset: asset)
    stub_blob_service(build_station_s3_service)

    travel_to(Time.utc(2026, 9, 2, 23, 0, 0))
    before_roll = described_class.call(station: station)
    travel_to(Time.utc(2026, 9, 3, 1, 0, 0))
    after_roll = described_class.call(station: station)

    before_url = before_roll[:entries].find { |entry| entry[:for_date] == "2026-09-03" }.dig(:media, :url)
    after_url = after_roll[:entries].find { |entry| entry[:for_date] == "2026-09-03" }.dig(:media, :url)

    expect(after_url).not_to eq(before_url)
  end

  it "builds a serialized package with the exact same etag and JSON body as call" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)
    stub_blob_service(build_station_s3_service)

    hash_package = described_class.call(station: station, now: Time.current)
    serialized = described_class.call_serialized(station: station, now: Time.current)

    expect(serialized.etag).to eq(hash_package[:etag])
    expect(serialized.body).to eq(JSON.generate(hash_package))
    expect(JSON.parse(serialized.body)).to eq(hash_package.deep_stringify_keys)
  end

  it "serializes the entries array to JSON only once when building the serialized body" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)
    allow(JSON).to receive(:generate).and_call_original

    serialized = described_class.call_serialized(station: station)
    serialized.body

    expect(JSON).to have_received(:generate).with(an_instance_of(Array)).once
    expect(JSON).to have_received(:generate).with(an_instance_of(Hash)).once
  end

  it "skips envelope JSON serialization until body is requested" do
    station, screen = station_with_screen
    asset = create(:media_asset, :ready, :with_png_file)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), offset_seconds: 0, asset: asset)
    create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), offset_seconds: 0, asset: asset)
    allow(JSON).to receive(:generate).and_call_original

    serialized = described_class.call_serialized(station: station)

    expect(serialized.etag).to be_present
    expect(JSON).to have_received(:generate).with(an_instance_of(Array)).once
    expect(JSON).not_to have_received(:generate).with(an_instance_of(Hash))
  end
end
