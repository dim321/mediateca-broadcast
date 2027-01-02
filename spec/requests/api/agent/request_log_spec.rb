# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Agent request logging", type: :request do
  it "logs duration for GET commands and stamps last_command_poll_at" do
    token = SecureRandom.hex(16)
    station = create(:station)
    station.assign_agent_token!(token)
    logged = []
    allow(Rails.logger).to receive(:info) { |msg| logged << msg.to_s }

    get "/api/agent/v1/commands", headers: agent_authorization_headers(token)

    expect(response).to have_http_status(:ok)
    expect(station.reload.last_command_poll_at).to be_present
    expect(logged.join).to include("agent_request")
    expect(logged.join).to include("duration_ms=")
    expect(logged.join).to include("path=/api/agent/v1/commands")
  end

  it "logs unauthorized command polls with an empty station_id" do
    logged = []
    allow(Rails.logger).to receive(:info) { |msg| logged << msg.to_s }

    get "/api/agent/v1/commands", headers: agent_authorization_headers("nope")

    expect(response).to have_http_status(:unauthorized)
    expect(logged.join).to include("agent_request station_id= method=GET")
    expect(logged.join).to include("status=401")
    expect(logged.join).to include("duration_ms=")
  end

  it "logs package requests without stamping last_command_poll_at" do
    token = SecureRandom.hex(16)
    station = create(:station)
    station.assign_agent_token!(token)
    logged = []
    allow(Rails.logger).to receive(:info) { |msg| logged << msg.to_s }

    get "/api/agent/v1/package", headers: agent_authorization_headers(token)

    expect(response).to have_http_status(:ok)
    expect(station.reload.last_command_poll_at).to be_nil
    expect(logged.join).to include("path=/api/agent/v1/package")
    expect(logged.join).to include("duration_ms=")
    expect(logged.join).to include("station_id=#{station.id}")
  end

  it "logs status 404 when an agent request raises RecordNotFound" do
    token = SecureRandom.hex(16)
    station = create(:station)
    station.assign_agent_token!(token)
    screen = create(:screen, station:)
    logged = []
    allow(Rails.logger).to receive(:info) { |msg| logged << msg.to_s }

    post "/api/agent/v1/play_events",
      params: {
        events: [ {
          screen_id: screen.id,
          media_asset_id: 0,
          started_at: Time.current.iso8601
        } ]
      },
      headers: agent_authorization_headers(token),
      as: :json

    expect(response).to have_http_status(:not_found)
    expect(logged.join).to include("path=/api/agent/v1/play_events")
    expect(logged.join).to include("status=404")
    expect(logged.join).to include("duration_ms=")
    expect(logged.join).to include("station_id=#{station.id}")
  end

  it "logs duration for agent uploads" do
    logged = []
    allow(Rails.logger).to receive(:info) { |msg| logged << msg.to_s }

    put "/api/agent/uploads/not-a-token",
      params: "x",
      headers: { "CONTENT_TYPE" => "image/png" }

    expect(response).to have_http_status(:forbidden)
    expect(logged.join).to include("agent_request")
    expect(logged.join).to include("path=/api/agent/uploads/not-a-token")
    expect(logged.join).to include("duration_ms=")
    expect(logged.join).to include("status=403")
  end
end
