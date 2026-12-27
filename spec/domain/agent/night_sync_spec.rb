# frozen_string_literal: true

require "rails_helper"

RSpec.describe Agent::NightSync do
  include ActiveSupport::Testing::TimeHelpers

  let(:hours) { { "mon" => [ { "start" => "09:00", "end" => "18:00" } ] } }

  it "enqueues both stations after close but issues only the first" do
    location = create(:location, time_zone: "UTC", operating_hours: hours)
    first = create(:station, location: location, name: "A")
    second = create(:station, location: location, name: "B")

    travel_to(Time.utc(2026, 12, 28, 18, 0, 0)) do
      described_class.enqueue_closed_stations!
      described_class.tick!
    end

    expect(first.agent_commands.pending.pluck(:command_type)).to contain_exactly(
      "flush_play_events", "sync_package"
    )
    expect(second.agent_commands.pending).to be_empty
    expect(StationNightSync.in_flight.count).to eq(1)
  end

  it "starts the next station after both commands ack" do
    location = create(:location, time_zone: "UTC", operating_hours: hours)
    first = create(:station, location: location, name: "A")
    second = create(:station, location: location, name: "B")

    travel_to(Time.utc(2026, 12, 28, 18, 0, 0)) do
      described_class.enqueue_closed_stations!
      described_class.tick!
      first.agent_commands.pending.find_each { |command| command.update!(status: "acked", finished_at: Time.current) }
      described_class.tick!
    end

    expect(second.agent_commands.pending.pluck(:command_type)).to contain_exactly(
      "flush_play_events", "sync_package"
    )
  end

  it "advances after 15 minutes even if commands stay pending" do
    location = create(:location, time_zone: "UTC", operating_hours: hours)
    first = create(:station, location: location, name: "A")
    second = create(:station, location: location, name: "B")

    travel_to(Time.utc(2026, 12, 28, 18, 0, 0)) do
      described_class.enqueue_closed_stations!
      described_class.tick!
    end
    travel_to(Time.utc(2026, 12, 28, 18, 15, 0)) { described_class.tick! }

    expect(first.agent_commands.pending.count).to eq(2)
    expect(second.agent_commands.pending.count).to eq(2)
  end

  it "keeps the next station queued while one command is pending before the timeout" do
    location = create(:location, time_zone: "UTC", operating_hours: hours)
    first = create(:station, location: location, name: "A")
    second = create(:station, location: location, name: "B")

    travel_to(Time.utc(2026, 12, 28, 18, 0, 0)) do
      described_class.enqueue_closed_stations!
      described_class.tick!
      first.agent_commands.pending.find_by!(command_type: "flush_play_events")
        .update!(status: "acked", finished_at: Time.current)
    end
    travel_to(Time.utc(2026, 12, 28, 18, 14, 59)) { described_class.tick! }

    expect(second.agent_commands).to be_empty
    expect(StationNightSync.in_flight.pluck(:station_id)).to eq([ first.id ])
  end

  it "serializes stations across locations" do
    2.times do
      create(:station, location: create(:location, time_zone: "UTC", operating_hours: hours))
    end

    described_class.enqueue_closed_stations!(now: Time.utc(2026, 12, 28, 18, 0, 0))
    2.times { described_class.tick!(now: Time.utc(2026, 12, 28, 18, 0, 0)) }

    expect(StationNightSync.group(:status).count).to eq("in_flight" => 1, "queued" => 1)
  end

  it "does not requeue a station already synced for the local date" do
    create(:station, location: create(:location, time_zone: "UTC", operating_hours: hours))

    described_class.enqueue_closed_stations!(now: Time.utc(2026, 12, 28, 18, 0, 0))
    StationNightSync.sole.done!
    described_class.enqueue_closed_stations!(now: Time.utc(2026, 12, 28, 18, 1, 0))

    expect(StationNightSync.sole).to be_done
  end

  it "skips open locations and locations without configured hours" do
    create(:station, location: create(:location, time_zone: "UTC", operating_hours: hours))
    create(:station, location: create(:location, time_zone: "UTC", operating_hours: {}))

    described_class.enqueue_closed_stations!(now: Time.utc(2026, 12, 28, 17, 59, 59))

    expect(StationNightSync.count).to eq(0)
  end

  it "enqueues a day without windows from local midnight" do
    create(:station, location: create(:location, time_zone: "Europe/Moscow", operating_hours: hours))

    described_class.enqueue_closed_stations!(now: Time.utc(2026, 12, 26, 21, 0, 0))

    expect(StationNightSync.sole.local_date).to eq(Date.new(2026, 12, 27))
  end
end
