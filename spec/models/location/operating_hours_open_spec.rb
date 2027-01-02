# frozen_string_literal: true

require "rails_helper"

RSpec.describe Location::OperatingHours do
  let(:hours) { { "mon" => [ { "start" => "09:00", "end" => "18:00" } ] } }
  let(:zone) { "UTC" }

  it "is open inside the Monday window" do
    now = Time.utc(2026, 12, 28, 10, 0, 0) # Monday
    expect(described_class.open_at?(hours, now, zone)).to be(true)
  end

  it "is closed in a gap and after the last window" do
    split = { "mon" => [
      { "start" => "09:00", "end" => "13:00" },
      { "start" => "14:00", "end" => "18:00" }
    ] }
    gap = Time.utc(2026, 12, 28, 13, 30, 0)
    expect(described_class.open_at?(split, gap, zone)).to be(false)
    expect(described_class.night_started?(split, gap, zone)).to be(false)
  end

  it "starts night at the last window close" do
    now = Time.utc(2026, 12, 28, 18, 0, 0)
    expect(described_class.night_started?(hours, now, zone)).to be(true)
  end

  it "treats a day with no windows as night from midnight" do
    sunday = Time.utc(2026, 12, 27, 0, 0, 0)
    expect(described_class.night_started?(hours, sunday, zone)).to be(true)
  end

  it "does not start night when hours are not configured" do
    expect(described_class.night_started?({}, Time.utc(2026, 12, 28, 23, 0, 0), zone)).to be(false)
  end
end
