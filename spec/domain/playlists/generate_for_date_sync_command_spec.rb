# frozen_string_literal: true

require "rails_helper"

RSpec.describe Playlists::GenerateForDate do
  include ActiveSupport::Testing::TimeHelpers

  let(:today) { Date.new(2026, 12, 28) }
  let(:monday_hours) { { "mon" => [ { "start" => "09:00", "end" => "18:00" } ] } }
  let(:station) { create_playlist_station!(time_zone: "UTC", hours: monday_hours) }

  before do
    create(:screen, station: station)
    create_cyclic_portrait!(station, filler_rotation: create_clip_rotation!(organization: create(:organization, :client)))
  end

  around do |example|
    travel_to(Time.utc(2026, 12, 28, 10, 0, 0)) { example.run }
  end

  it "enqueues sync_package when today's playlist is persisted in an open window" do
    expect do
      described_class.call(station: station, for_date: today)
    end.to change { station.agent_commands.pending.where(command_type: "sync_package").count }.from(0).to(1)
  end

  it "does not enqueue when the fingerprint is unchanged" do
    described_class.call(station: station, for_date: today)
    station.agent_commands.update_all(status: "acked", finished_at: Time.current)

    expect do
      described_class.call(station: station, for_date: today)
    end.not_to change { station.agent_commands.where(command_type: "sync_package").count }
  end

  it "does not enqueue for tomorrow" do
    expect do
      described_class.call(station: station, for_date: today + 1)
    end.not_to change { station.agent_commands.pending.where(command_type: "sync_package").count }
  end

  it "does not enqueue when the location window is closed" do
    travel_to Time.utc(2026, 12, 28, 19, 0, 0)

    expect do
      described_class.call(station: station, for_date: today)
    end.not_to change { station.agent_commands.pending.where(command_type: "sync_package").count }
  end
end
