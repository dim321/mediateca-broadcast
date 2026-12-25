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
