# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::Agent::V2::Packages", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers
  include StationS3Helpers

  def create_day_playlist(station, screen, for_date:, asset:)
    playlist = create(
      :playlist,
      station: station,
      for_date: for_date,
      broadcast_day_starts_at: Time.utc(for_date.year, for_date.month, for_date.day, 2, 0, 0),
      generated_at: Time.current
    )
    create(
      :playlist_item,
      playlist: playlist,
      media_asset: asset,
      position: 1,
      offset_seconds: 0,
      duration_seconds: 10,
      source_kind: "filler"
    ).tap do |item|
      item.screens = [ screen ]
      item.save!
    end
  end

  describe "GET /api/agent/v2/package" do
    around do |example|
      travel_to(Time.utc(2026, 9, 2, 18, 0, 0), &example)
    end

    it "returns timed entries from today and tomorrow and leaves v1 as overlapping plans (AE9)" do
      client = create(:organization, :client)
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      today_asset = create(:media_asset, :ready, :with_png_file)
      tomorrow_asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: today_asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: tomorrow_asset)

      rotation = create(:rotation, organization: client)
      plan_asset = create(:media_asset, :ready, :content_validated, :with_png_file, organization: client)
      create(:rotation_item, rotation: rotation, media_asset: plan_asset, position: 1)
      group = create(:broadcast_point_group, organization: client)
      create(:broadcast_point_group_membership, broadcast_point_group: group, screen: screen)
      plan = create(
        :media_plan,
        organization: client,
        rotation: rotation,
        broadcast_point_group: group,
        starts_at: 1.hour.ago,
        ends_at: 2.hours.from_now
      )

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.headers["Cache-Control"]).to include("private").and include("must-revalidate")
      expect(response.parsed_body["entries"].pluck("media").pluck("id")).to eq([ today_asset.id, tomorrow_asset.id ])
      expect(response.parsed_body["entries"].first).to have_key("media")
      expect(response.parsed_body).to have_key("screen_map")

      get "/api/agent/v1/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("items", "screen_map")
      expect(response.parsed_body["items"].pluck("media_plan_id")).to eq([ plan.id ])
    end

    it "returns empty entries and enqueues generate when there is no current playlist (AE10)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      token = station.assign_agent_token!

      expect {
        get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      }.to have_enqueued_job(Playlists::GenerateForDateJob).at_least(:once)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["entries"]).to eq([])
      expect(response.parsed_body["screen_map"]).to eq({})
    end

    it "returns empty entries for a closed-day current playlist without falling back to v1 shape (AE10)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      create(:playlist, station: station, for_date: Date.new(2026, 9, 2), generated_at: Time.current)
      create(:playlist, station: station, for_date: Date.new(2026, 9, 3), generated_at: Time.current)
      token = station.assign_agent_token!

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["entries"]).to eq([])
      expect(response.parsed_body).not_to have_key("items")
    end

    it "returns 304 when If-None-Match matches the etag (AE11)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      etag = response.headers["ETag"]
      expect(response).to have_http_status(:ok)
      expect(etag).to be_present

      get "/api/agent/v2/package",
        headers: agent_authorization_headers(token).merge("If-None-Match" => etag),
        as: :json

      expect(response).to have_http_status(:not_modified)
    end

    it "returns 200 with a new body after the playlist etag changes (AE11)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      first_asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: first_asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: first_asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      previous_etag = response.headers["ETag"]

      Playlist.current.where(station: station, for_date: Date.new(2026, 9, 2)).find_each do |playlist|
        playlist.items.destroy_all
        playlist.update_columns(status: Playlist.statuses.fetch("superseded"))
      end
      replacement = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: replacement)

      get "/api/agent/v2/package",
        headers: agent_authorization_headers(token).merge("If-None-Match" => previous_etag),
        as: :json

      expect(response).to have_http_status(:ok)
      expect(response.headers["ETag"]).not_to eq(previous_etag)
      expect(response.parsed_body["entries"].first.dig("media", "id")).to eq(replacement.id)
    end

    it "includes millisecond timing beside integer v2 fields" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      today_item = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      today_item.update!(duration_ms: 10_040, offset_ms: 10_040, duration_seconds: 10, offset_seconds: 10)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      entry = response.parsed_body["entries"].find { |row| row["for_date"] == "2026-09-02" }
      expect(entry.values_at("duration_seconds", "offset_seconds")).to all(be_a(Integer))
      expect(entry.values_at("duration_ms", "offset_ms")).to eq([ 10_040, 10_040 ])
      expect(entry["starts_at"]).to eq("2026-09-02T02:00:10.040Z")
    end

    it "keeps GET /api/agent/v1/package without millisecond keys" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      token = station.assign_agent_token!

      get "/api/agent/v1/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("items", "screen_map")
      expect(response.parsed_body).not_to have_key("entries")
      Array(response.parsed_body["items"]).each do |item|
        expect(item.keys).not_to include("duration_ms", "offset_ms")
      end
    end

    it "returns 401 without a valid agent token" do
      get "/api/agent/v2/package", as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to eq("error" => "unauthorized")
    end

    it "does not add screen wiring fields to the package" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location:, offline_cache_hours: 24)
      screen = wired_screen(station, ip: "192.168.33.182")
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset:)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset:)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(deep_keys(response.parsed_body)).not_to include("adb_serial", "mac", "stream_port")
    end

    it "returns Thruster-compressible JSON headers for the package response" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/json")
      expect(response.headers["Cache-Control"]).to eq("private, must-revalidate")
      expect(response.headers["Content-Encoding"]).to be_nil
    end

    it "memoizes media URLs and avoids duplicate JSON serialization on 200 OK" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)
      allow(Agent::BroadcastMediaUrl).to receive(:call).and_call_original
      allow(JSON).to receive(:generate).and_call_original
      allow(ActiveSupport::JSON).to receive(:encode).and_call_original

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json

      expect(Agent::BroadcastMediaUrl).to have_received(:call).once
      expect(JSON).to have_received(:generate).with(an_instance_of(Array)).once
      expect(ActiveSupport::JSON).not_to have_received(:encode).with(hash_including(:entries), any_args)
      expect(response.body).to eq(JSON.generate(Playlists::PackageFromPlaylists.call(station: station)))
    end

    it "returns 304 from a valid snapshot without signing media URLs (AE1)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      etag = response.headers["ETag"]

      allow(Playlists::PackageFromPlaylists).to receive(:call_serialized).and_call_original
      allow(Agent::BroadcastMediaUrl).to receive(:call).and_call_original

      get "/api/agent/v2/package",
        headers: agent_authorization_headers(token).merge("If-None-Match" => etag),
        as: :json

      expect(response).to have_http_status(:not_modified)
      expect(response.body).to be_empty
      expect(response.headers["Cache-Control"]).to eq("private, must-revalidate")
      expect(Playlists::PackageFromPlaylists).not_to have_received(:call_serialized)
      expect(Agent::BroadcastMediaUrl).not_to have_received(:call)
    end

    it "does not read snapshot payload or playlist items on a valid 304 (AE12)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      etag = response.headers["ETag"]

      sql = sql_during do
        get "/api/agent/v2/package",
          headers: agent_authorization_headers(token).merge("If-None-Match" => etag),
          as: :json
      end

      expect(response).to have_http_status(:not_modified)
      expect(sql.grep(/playlist_items/i)).to be_empty
      expect(sql.grep(/station_package_snapshots/i).join).not_to match(/payload/i)
    end

    it "restamps generated_at on a valid snapshot 200 without rebuilding entries" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      first = response.parsed_body
      allow(Playlists::PackageFromPlaylists).to receive(:call_serialized).and_call_original

      travel 5.seconds
      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["etag"]).to eq(first["etag"])
      expect(response.parsed_body["entries"]).to eq(first["entries"])
      expect(response.parsed_body["screen_map"]).to eq(first["screen_map"])
      expect(response.parsed_body["generated_at"]).not_to eq(first["generated_at"])
      expect(Playlists::PackageFromPlaylists).not_to have_received(:call_serialized)
    end

    it "stops returning 304 for the old etag after the signing bucket rolls (AE4)" do
      location = create(:location, time_zone: "Asia/Krasnoyarsk")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 4), asset: asset)
      stub_blob_service(build_station_s3_service)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      etag = response.headers["ETag"]

      travel_to(Time.utc(2026, 9, 3, 0, 0, 0))
      get "/api/agent/v2/package",
        headers: agent_authorization_headers(token).merge("If-None-Match" => etag),
        as: :json

      expect(response).not_to have_http_status(:not_modified)
      expect(response).to have_http_status(:ok)
    end

    it "drops the previous location-TZ day from the package after midnight (AE5)" do
      location = create(:location, time_zone: "Asia/Krasnoyarsk")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      today_asset = create(:media_asset, :ready, :with_png_file)
      tomorrow_asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: today_asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 4), asset: tomorrow_asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      expect(response.parsed_body["entries"].pluck("for_date")).to eq([ "2026-09-03", "2026-09-04" ])

      travel_to(Time.find_zone!("Asia/Krasnoyarsk").local(2026, 9, 4, 0, 0, 1))
      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["entries"].pluck("for_date")).not_to include("2026-09-03")
    end

    it "enqueues a missing horizon date again on a matching 304 (AE11)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      etag = response.headers["ETag"]

      expect {
        get "/api/agent/v2/package",
          headers: agent_authorization_headers(token).merge("If-None-Match" => etag),
          as: :json
      }.to have_enqueued_job(Playlists::GenerateForDateJob).with(station.id, "2026-09-03").at_least(:once)

      expect(response).to have_http_status(:not_modified)
    end

    it "returns 200 with a new etag after an on-air media destroy (AE7)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      gone = create(:media_asset, :ready, :with_png_file)
      kept = create(:media_asset, :ready, :with_png_file)
      today_item = create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: gone)
      create(
        :playlist_item,
        playlist: today_item.playlist,
        media_asset: kept,
        position: 2,
        offset_seconds: 20,
        duration_seconds: 10,
        source_kind: "filler"
      ).tap do |item|
        item.screens = [ screen ]
        item.save!
      end
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: kept)

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      previous_etag = response.headers["ETag"]
      gone.destroy!

      get "/api/agent/v2/package",
        headers: agent_authorization_headers(token).merge("If-None-Match" => previous_etag),
        as: :json

      expect(response).to have_http_status(:ok)
      expect(response.headers["ETag"]).not_to eq(previous_etag)
      expect(response.parsed_body["entries"].pluck("media").pluck("id")).to eq([ kept.id, kept.id ])
    end
  end

  def sql_during
    statements = []
    callback = lambda { |*, payload| statements << payload[:sql] }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    statements
  end

  def deep_keys(value)
    case value
    when Hash
      value.keys + value.values.flat_map { |nested| deep_keys(nested) }
    when Array
      value.flat_map { |nested| deep_keys(nested) }
    else
      []
    end
  end
end
