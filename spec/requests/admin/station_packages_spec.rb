# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin station packages", type: :request do
  include ActiveJob::TestHelper

  let(:operator_org) { create(:organization, :operator) }
  let(:operator) { create(:user, :manager, organization: operator_org) }
  let(:location) { create(:location) }
  let(:station) { create(:station, location: location, offline_cache_hours: 24) }

  context "when signed in as operator" do
    before { sign_in_as(operator) }

    it "returns the v2 package JSON" do
      get admin_station_package_path(station, version: "v2")

      payload = JSON.parse(response.body)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/json")
      expect(payload).to include("entries", "screen_map", "etag")
    end

    it "returns the v3 package JSON" do
      get admin_station_package_path(station, version: "v3")

      payload = JSON.parse(response.body)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/json")
      expect(payload).to include("catalog", "entries", "etag")
      expect(payload).not_to have_key("screen_map")
    end

    it "returns the same v2 JSON as the agent package" do
      screen = create(:screen, station: station)
      token = station.assign_agent_token!
      asset = create(:media_asset, :ready, :with_png_file)
      create(
        :playlist,
        station: station,
        for_date: Date.current,
        broadcast_day_starts_at: Time.current.beginning_of_day,
        generated_at: Time.current
      ).tap do |playlist|
        item = create(:playlist_item, playlist: playlist, media_asset: asset, position: 1, offset_seconds: 0,
          duration_seconds: 10, source_kind: "filler")
        item.screens = [ screen ]
        item.save!
      end

      get "/api/agent/v2/package", headers: agent_authorization_headers(token), as: :json
      agent_payload = response.parsed_body
      get admin_station_package_path(station, version: "v2")

      expect(JSON.parse(response.body).slice("etag", "entries", "screen_map"))
        .to eq(agent_payload.slice("etag", "entries", "screen_map"))
    end

    it "enqueues GenerateForDateJob when the package is missing horizon playlists" do
      expect {
        get admin_station_package_path(station, version: "v2")
      }.to have_enqueued_job(Playlists::GenerateForDateJob).at_least(:once)

      expect(response).to have_http_status(:ok)
    end
  end

  it "redirects a client user away from the package JSON" do
    client = create(:user, :manager, organization: create(:organization))
    sign_in_as(client)

    get admin_station_package_path(station, version: "v2")

    expect(response).to redirect_to(login_path)
  end
end
