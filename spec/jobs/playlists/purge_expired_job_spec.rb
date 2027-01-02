# frozen_string_literal: true

require "rails_helper"

RSpec.describe Playlists::PurgeExpiredJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  it "deletes playlists older than 14 days including superseded and keeps today (AE13)" do
    travel_to Time.utc(2026, 9, 16, 12, 0, 0) do
      old_station = create(:station)
      today_station = create(:station)
      old_current = create(:playlist, station: old_station, for_date: Date.new(2026, 9, 1), status: "current")
      old_superseded = create(
        :playlist,
        station: old_station,
        for_date: Date.new(2026, 9, 1),
        status: "superseded",
        version: 1
      )
      today = create(:playlist, station: today_station, for_date: Date.new(2026, 9, 16), status: "current")
      cutoff_day = create(:playlist, station: create(:station), for_date: Date.new(2026, 9, 2), status: "current")

      described_class.perform_now

      expect(Playlist.find_by(id: old_current.id)).to be_nil
      expect(Playlist.find_by(id: old_superseded.id)).to be_nil
      expect(Playlist.find_by(id: today.id)).to eq(today)
      expect(Playlist.find_by(id: cutoff_day.id)).to eq(cutoff_day)
    end
  end

  it "deletes superseded playlists older than the retention window and keeps recent ones" do
    travel_to Time.utc(2026, 9, 16, 12, 0, 0) do
      station = create(:station)
      current = create(
        :playlist,
        station: station,
        for_date: Date.new(2026, 9, 16),
        status: "current",
        generated_at: 12.hours.ago
      )
      recent = create(
        :playlist,
        station: station,
        for_date: Date.new(2026, 9, 16),
        status: "superseded",
        version: 2,
        generated_at: 2.days.ago
      )
      stale = create(
        :playlist,
        station: station,
        for_date: Date.new(2026, 9, 12),
        status: "superseded",
        version: 1,
        generated_at: 4.days.ago
      )

      described_class.perform_now

      expect(Playlist.find_by(id: current.id)).to eq(current)
      expect(Playlist.find_by(id: recent.id)).to eq(recent)
      expect(Playlist.find_by(id: stale.id)).to be_nil
    end
  end

  it "deletes superseded playlists with a blank generated_at" do
    travel_to Time.utc(2026, 9, 16, 12, 0, 0) do
      stale = create(
        :playlist,
        for_date: Date.new(2026, 9, 16),
        status: "superseded",
        generated_at: nil
      )

      described_class.perform_now

      expect(Playlist.find_by(id: stale.id)).to be_nil
    end
  end

  it "cascades items and item screens when a stale superseded playlist is deleted" do
    travel_to Time.utc(2026, 9, 16, 12, 0, 0) do
      stale = create(
        :playlist,
        for_date: Date.new(2026, 9, 12),
        status: "superseded",
        generated_at: 4.days.ago
      )
      item = create(:playlist_item, playlist: stale, position: 1)
      screen_link_id = item.playlist_item_screens.first.id

      described_class.perform_now

      expect(PlaylistItem.find_by(id: item.id)).to be_nil
      expect(PlaylistItemScreen.find_by(id: screen_link_id)).to be_nil
    end
  end

  it "keeps a superseded playlist generated more than 3 days ago when a play is still inside 48 hours" do
    travel_to Time.utc(2026, 9, 16, 12, 0, 0) do
      operator = create(:organization, :operator)
      station = create(:station, location: create(:location, time_zone: "UTC"), offline_cache_hours: 72)
      screen = create(:screen, station: station)
      listed = create(:media_asset, :ready, :with_png_file, organization: operator)
      aired = create(:media_asset, :ready, :with_png_file, organization: operator)
      current = create(:playlist, station: station, for_date: Date.new(2026, 9, 16), generated_at: Time.current)
      create(:playlist_item, playlist: current, media_asset: listed, source_kind: "filler", position: 1).tap do |item|
        item.screens = [ screen ]
        item.save!
      end
      superseded = create(
        :playlist,
        station: station,
        for_date: Date.new(2026, 9, 16),
        generated_at: 4.days.ago,
        status: "superseded",
        version: 1
      )
      create(:playlist_item, playlist: superseded, media_asset: aired, source_kind: "filler", position: 1).tap do |item|
        item.screens = [ screen ]
        item.save!
      end

      described_class.perform_now

      expect(Playlist.find_by(id: superseded.id)).to eq(superseded)
      result = Playlists::ResolvePlayEvent.call(
        station: station,
        screen: screen,
        media_asset_id: aired.id,
        started_at: 10.hours.ago
      )
      expect(result.media_asset).to eq(aired)
    end
  end

  it "keeps superseded retention longer than the play-event window" do
    expect(described_class::SUPERSEDED_RETENTION).to be > Playlists::ResolvePlayEvent::SUPERSEDED_WINDOW
  end

  it "is registered as an hourly production recurring job" do
    config = YAML.load_file(Rails.root.join("config/recurring.yml"))
    entry = config.fetch("production").fetch("purge_expired_playlists")

    expect(entry.fetch("class")).to eq("Playlists::PurgeExpiredJob")
    expect(entry.fetch("queue")).to eq("default")
    expect(entry.fetch("schedule")).to eq("every hour")
  end
end
