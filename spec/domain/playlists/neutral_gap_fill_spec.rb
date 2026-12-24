# frozen_string_literal: true

require "rails_helper"

RSpec.describe Playlists::NeutralGapFill do
  def clip(name, duration_seconds, position)
    { media_asset: name, duration_seconds: duration_seconds, position: position }
  end

  it "places the longest clip that fits, then the next longest that fits the remainder" do
    placed = described_class.call(
      clips: [ clip(:medium, 25, 0), clip(:long, 30, 1) ],
      window_seconds: 60_000
    )

    expect(placed.map { |pick| pick[:duration_seconds] }).to eq([ 30, 25 ])
    expect(placed.map { |pick| pick[:media_asset] }).to eq([ :long, :medium ])
  end

  it "skips a longer clip that does not fit the remainder and takes the next one that does" do
    placed = described_class.call(
      clips: [ clip(:mid, 20, 0), clip(:long, 30, 1), clip(:short, 15, 2) ],
      window_seconds: 45_000
    )

    expect(placed.map { |pick| pick[:duration_seconds] }).to eq([ 30, 15 ])
  end

  it "repeats the catalog until no eligible clip fits the remainder" do
    placed = described_class.call(
      clips: [ clip(:only, 10, 0) ],
      window_seconds: 25_000
    )

    expect(placed.map { |pick| pick[:duration_seconds] }).to eq([ 10, 10 ])
  end

  it "leaves the window empty when every clip is longer than it" do
    placed = described_class.call(
      clips: [ clip(:long, 30, 0) ],
      window_seconds: 20_000
    )

    expect(placed).to eq([])
  end

  it "fits a measured clip into a millisecond remainder and then a shorter remainder clip" do
    placed = described_class.call(
      clips: [
        { media_asset: :measured, duration_ms: 10_040, position: 0 },
        { media_asset: :tail, duration_ms: 3_960, position: 1 }
      ],
      window_seconds: 15_000
    )

    expect(placed.map { |pick| pick[:media_asset] }).to eq([ :measured, :tail ])
    expect(placed.map { |pick| pick[:duration_ms] }).to eq([ 10_040, 3_960 ])
  end
end
