# frozen_string_literal: true

require "rails_helper"

RSpec.describe Agent::Commands::EnqueueStation do
  let(:station) { create(:station) }

  it "creates a pending station command" do
    command = described_class.call(station: station, type: "sync_package")

    expect(command).to be_pending
    expect(command.command_type).to eq("sync_package")
    expect(command.screen).to be_nil
  end

  it "returns the existing pending command of the same type" do
    first = described_class.call(station: station, type: "report_telemetry")
    second = described_class.call(station: station, type: "report_telemetry")

    expect(second.id).to eq(first.id)
    expect(station.agent_commands.pending.where(command_type: "report_telemetry").count).to eq(1)
  end

  it "rejects a screen command type" do
    expect do
      described_class.call(station: station, type: "restart_stream")
    end.to raise_error(ArgumentError)
  end
end
