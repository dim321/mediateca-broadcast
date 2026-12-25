# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::Agent::V3::Packages", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  def create_day_playlist(station, screen, for_date:, asset:, duration_seconds: 10)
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
      duration_seconds: duration_seconds,
      source_kind: "filler"
    ).tap do |item|
      item.screens = [ screen ]
      item.save!
    end
  end

  describe "GET /api/agent/v3/package" do
    around do |example|
      travel_to(Time.utc(2026, 9, 2, 2, 0, 5), &example)
    end

    it "returns catalog and remaining entries with header ETag and Cache-Control" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      today_asset = create(:media_asset, :ready, :with_png_file)
      tomorrow_asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: today_asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: tomorrow_asset)

      get "/api/agent/v3/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.headers["Cache-Control"]).to eq("private, must-revalidate")
      expect(response.headers["ETag"]).to be_present
      expect(response.parsed_body["catalog"].pluck("id")).to eq([ today_asset.id, tomorrow_asset.id ].sort)
      expect(response.parsed_body["entries"].pluck("media_id")).to eq([ today_asset.id, tomorrow_asset.id ])
      expect(response.parsed_body["entries"]).to all(satisfy { |entry| !entry.key?("media") })
      expect(response.parsed_body).not_to have_key("screen_map")
      expect(response.parsed_body).not_to have_key("schema_version")
    end

    it "returns 304 with an empty body and does not serialize the body" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v3/package", headers: agent_authorization_headers(token), as: :json
      etag = response.headers["ETag"]

      allow(Playlists::PackageV3FromPlaylists).to receive(:call_serialized).and_call_original
      allow(Playlists::PackageV3FromPlaylists).to receive(:call_unclipped).and_call_original

      get "/api/agent/v3/package",
        headers: agent_authorization_headers(token).merge("If-None-Match" => etag),
        as: :json

      expect(response).to have_http_status(:not_modified)
      expect(response.body).to be_empty
      expect(Playlists::PackageV3FromPlaylists).not_to have_received(:call_serialized)
      expect(Playlists::PackageV3FromPlaylists).not_to have_received(:call_unclipped)
    end

    it "returns 304 when a clip ended and the compact horizon is unchanged" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset, duration_seconds: 10)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v3/package", headers: agent_authorization_headers(token), as: :json
      etag = response.headers["ETag"]
      expect(response.parsed_body["entries"].pluck("for_date")).to eq([ "2026-09-02", "2026-09-03" ])

      travel_to(Time.utc(2026, 9, 2, 2, 0, 11))
      get "/api/agent/v3/package",
        headers: agent_authorization_headers(token).merge("If-None-Match" => etag),
        as: :json

      expect(response).to have_http_status(:not_modified)
      expect(response.headers["ETag"]).to eq(etag)
    end

    it "returns clipped entries with the same etag after a clip ends (AE3)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset, duration_seconds: 10)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

      get "/api/agent/v3/package", headers: agent_authorization_headers(token), as: :json
      etag = response.headers["ETag"]
      allow(Playlists::PackageV3FromPlaylists).to receive(:call_unclipped).and_call_original

      travel_to(Time.utc(2026, 9, 2, 2, 0, 11))
      get "/api/agent/v3/package", headers: agent_authorization_headers(token), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.headers["ETag"]).to eq(etag)
      expect(response.parsed_body["entries"].pluck("for_date")).to eq([ "2026-09-03" ])
      expect(response.parsed_body["catalog"].pluck("id")).to eq([ asset.id ])
      expect(Playlists::PackageV3FromPlaylists).not_to have_received(:call_unclipped)
    end

    it "returns empty catalog and entries and enqueues generate when no current playlist exists" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      token = station.assign_agent_token!

      expect {
        get "/api/agent/v3/package", headers: agent_authorization_headers(token), as: :json
      }.to have_enqueued_job(Playlists::GenerateForDateJob).at_least(:once)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["catalog"]).to eq([])
      expect(response.parsed_body["entries"]).to eq([])
      expect(response.parsed_body).not_to have_key("items")
    end

    it "returns today's remaining rows and enqueues generate when tomorrow is missing (AE5)" do
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)

      expect {
        get "/api/agent/v3/package", headers: agent_authorization_headers(token), as: :json
      }.to have_enqueued_job(Playlists::GenerateForDateJob).with(station.id, "2026-09-03").at_least(:once)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["entries"].pluck("media_id")).to eq([ asset.id ])
      expect(response.parsed_body["catalog"].pluck("id")).to eq([ asset.id ])
    end

    it "returns 401 without a valid agent token and never 204" do
      get "/api/agent/v3/package", as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(response).not_to have_http_status(:no_content)
      expect(response.parsed_body).to eq("error" => "unauthorized")
    end

    it "leaves v1 overlapping plans and v2 nested media unchanged" do
      client = create(:organization, :client)
      location = create(:location, time_zone: "UTC")
      station = create(:station, location: location, offline_cache_hours: 24)
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 2), asset: asset)
      create_day_playlist(station, screen, for_date: Date.new(2026, 9, 3), asset: asset)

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

      get "/api/agent/v1/package", headers: agent_authorization_headers(token), as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("items", "screen_map")
      expect(response.parsed_body["items"].pluck("media_plan_id")).to eq([ plan.id ])

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["entries"].first).to have_key("media")
      expect(response.parsed_body).to have_key("screen_map")
      expect(response.parsed_body["entries"].pluck("media").pluck("id")).to eq([ asset.id, asset.id ])
    end
  end
end
