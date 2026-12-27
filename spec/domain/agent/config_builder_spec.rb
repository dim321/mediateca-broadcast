# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Agent::ConfigBuilder do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  describe '.call' do
    around do |example|
      travel_to(wiring_time) { example.run }
    end

    it 'builds cache policy and the station screen map' do
      station = create(:station, offline_cache_hours: 12)
      screen = create(:screen, station:)

      expect(described_class.call(station:)).to eq(
        station_id: station.id,
        offline_cache_hours: 12,
        time_zone: "Etc/UTC",
        operating_hours: station.location.operating_hours,
        screens: [
          {
            id: screen.id,
            name: screen.name,
            orientation: 'landscape'
          }
        ]
      )
    end

    it "returns the IANA identifier when the location stores a Rails zone name" do
      station = create(:station, location: create(:location, time_zone: "Krasnoyarsk"))

      expect(described_class.call(station:)[:time_zone]).to eq("Asia/Krasnoyarsk")
      expect(station.location.reload.time_zone).to eq("Krasnoyarsk")
    end

    it "includes device_kind when set on the screen" do
      station = create(:station, offline_cache_hours: 12)
      screen = create(:screen, station:, device_kind: "mediabox")

      expect(described_class.call(station:)[:screens]).to eq([
        {
          id: screen.id,
          name: screen.name,
          orientation: "landscape",
          device_kind: "mediabox"
        }
      ])
    end

    it "omits tv_monitor when the station has no settings row" do
      station = create(:station)

      expect(described_class.call(station:)).not_to have_key(:tv_monitor)
    end

    it "includes an explicit auto-restart boolean when settings exist" do
      station = create(:station)
      create(:station_tv_monitor, station:, health_interval_seconds: 15,
        auto_restart_when_not_playing: false, telemetry_interval_seconds: 45)

      expect(described_class.call(station:)).to include(
        tv_monitor: {
          health_interval_seconds: 15,
          auto_restart_when_not_playing: false,
          telemetry_interval_seconds: 45
        }
      )
    end

    it "adds adb serial, canonical mac and a pool port for a wired screen with a timeline" do
      station = wiring_station
      screen = wired_screen(station, ip: "192.168.33.182", mac: "78-53-33-4B-2C-29", name: "Entrance")
      asset = create(:media_asset, :ready, :with_png_file)
      cover_horizon_with_slot(station, screen, asset:)

      payload = described_class.call(station:)

      expect(payload[:screens]).to eq([
        {
          id: screen.id,
          name: "Entrance",
          orientation: "landscape",
          adb_serial: "192.168.33.182:5555",
          mac: "78:53:33:4b:2c:29",
          stream_port: 8091
        }
      ])
    end

    it "strips an inet host prefix from the adb serial" do
      station = wiring_station
      screen = wired_screen(station, ip: "192.168.33.182")
      screen.update_columns(ip_address: "192.168.33.182/32")
      asset = create(:media_asset, :ready, :with_png_file)
      cover_horizon_with_slot(station, screen.reload, asset:)

      payload = described_class.call(station:)

      expect(payload[:screens].first[:adb_serial]).to eq("192.168.33.182:5555")
    end

    it "gives two screens with the same slots one port and splits different slots" do
      station = wiring_station
      shared_asset = create(:media_asset, :ready, :with_png_file)
      other_asset = create(:media_asset, :ready, :with_png_file)
      entrance = wired_screen(station, ip: "192.168.33.182", mac: "78:53:33:4b:2c:29", name: "Entrance")
      hall = wired_screen(station, ip: "192.168.33.183", mac: "78:53:33:4b:2c:30", name: "Hall")
      window = wired_screen(station, ip: "192.168.33.184", mac: "78:53:33:4b:2c:31", name: "Window")
      cover_horizon(station).each do |playlist|
        add_slot(playlist, entrance, asset: shared_asset)
        add_slot(playlist, hall, asset: shared_asset)
        add_slot(playlist, window, asset: other_asset, offset_seconds: 30)
      end

      screens = described_class.call(station:)[:screens].index_by { |item| item[:name] }

      expect(screens["Entrance"][:stream_port]).to eq(screens["Hall"][:stream_port])
      expect(screens["Window"][:stream_port]).not_to eq(screens["Entrance"][:stream_port])
      expect(station.stream_channels.count).to eq(2)
    end

    it "keeps an unwired screen in the list with only identity fields" do
      station = wiring_station
      wired = wired_screen(station, ip: "192.168.33.182", name: "Entrance")
      dark = create(:screen, station:, name: "Window", network_registered: false, ip_address: nil, mac_address: nil)
      asset = create(:media_asset, :ready, :with_png_file)
      cover_horizon_with_slot(station, wired, asset:)

      screens = described_class.call(station:)[:screens].index_by { |item| item[:name] }

      expect(screens["Window"]).to eq(id: dark.id, name: "Window", orientation: "landscape")
      expect(screens["Entrance"]).to have_key(:stream_port)
    end

    it "omits mac without a hardware address and omits the port for an empty timeline" do
      station = wiring_station
      silent = wired_screen(station, ip: "192.168.33.182", mac: nil, name: "Silent")
      cover_horizon(station)

      screen = described_class.call(station:)[:screens].first

      expect(screen[:adb_serial]).to eq("192.168.33.182:5555")
      expect(screen).not_to have_key(:mac)
      expect(screen).not_to have_key(:stream_port)
      expect(silent).to be_persisted
      expect(station.stream_channels).to be_empty
    end

    it "returns the same port on the second call and reuses it for a new screen with the known timeline" do
      station = wiring_station
      first = wired_screen(station, ip: "192.168.33.182", name: "Entrance")
      asset = create(:media_asset, :ready, :with_png_file)
      cover_horizon_with_slot(station, first, asset:)
      first_port = described_class.call(station:)[:screens].first[:stream_port]

      second_port = described_class.call(station:)[:screens].first[:stream_port]
      hall = wired_screen(station, ip: "192.168.33.183", mac: "78:53:33:4b:2c:30", name: "Hall")
      cover_horizon(station).each { |playlist| add_slot(playlist, hall, asset:) }
      ports = described_class.call(station:)[:screens].map { |item| item[:stream_port] }

      expect(second_port).to eq(first_port)
      expect(ports).to eq([ first_port, first_port ])
      expect(station.stream_channels.count).to eq(1)
    end

    it "does not open or close channels while a horizon day is missing" do
      station = wiring_station
      screen = wired_screen(station, ip: "192.168.33.182", name: "Entrance")
      asset = create(:media_asset, :ready, :with_png_file)
      cover_horizon(station)
      add_slot(horizon_playlist(station, HORIZON_DAY), screen, asset:)
      described_class.call(station:)
      station.playlists.current.find_by!(for_date: HORIZON_DAY + 1).update_columns(status: "superseded")
      stranger = wired_screen(station, ip: "192.168.33.183", mac: "78:53:33:4b:2c:30", name: "Hall")
      add_slot(horizon_playlist(station, HORIZON_DAY), stranger, asset: create(:media_asset, :ready, :with_png_file))

      screens = described_class.call(station:)[:screens].index_by { |item| item[:name] }

      expect(screens["Entrance"][:stream_port]).to eq(8091)
      expect(screens["Hall"]).not_to have_key(:stream_port)
      expect(station.stream_channels.pluck(:stream_port)).to eq([ 8091 ])
    end

    it "drops the channel once a complete horizon no longer uses its digest" do
      station = wiring_station
      screen = wired_screen(station, ip: "192.168.33.182")
      asset = create(:media_asset, :ready, :with_png_file)
      cover_horizon_with_slot(station, screen, asset:)
      described_class.call(station:)
      screen.reload.update!(network_registered: false)

      payload = described_class.call(station:)

      expect(payload[:screens].first.keys).to eq(%i[id name orientation])
      expect(station.stream_channels).to be_empty
    end

    it "does not enqueue playlist generation when the horizon is incomplete" do
      station = wiring_station
      wired_screen(station, ip: "192.168.33.182")

      expect {
        described_class.call(station:)
      }.not_to have_enqueued_job(Playlists::GenerateForDateJob)
    end

    it "does not load playlist items when stored slots and fingerprint are ready" do
      station = wiring_station
      screen = wired_screen(station, ip: "192.168.33.182")
      asset = create(:media_asset, :ready, :with_png_file)
      persist_ready_slots(cover_horizon_with_slot(station, screen, asset:))

      sql = sql_during { described_class.call(station:) }

      expect(sql.grep(/playlist_items/i)).to be_empty
      expect(described_class.call(station:)[:screens].first[:stream_port]).to eq(8091)
    end

    it "does not treat NULL slots as an empty timeline" do
      station = wiring_station
      screen = wired_screen(station, ip: "192.168.33.182")
      asset = create(:media_asset, :ready, :with_png_file)
      playlists = cover_horizon_with_slot(station, screen, asset:)
      playlists.each { |playlist| playlist.update_columns(fingerprint: "ready", timeline_slots: nil) }

      payload = described_class.call(station:)

      expect(payload[:screens].first[:stream_port]).to eq(8091)
      expect(playlists.map { |playlist| playlist.reload.timeline_slots }).to all(be_present)
    end

    it "does not change playlist updated_at when backfilling NULL timeline_slots" do
      station = wiring_station
      screen = wired_screen(station, ip: "192.168.33.182")
      asset = create(:media_asset, :ready, :with_png_file)
      playlists = cover_horizon_with_slot(station, screen, asset:)
      stamped_at = Time.utc(2026, 10, 15, 12, 0, 0)
      playlists.each do |playlist|
        playlist.update_columns(fingerprint: "ready", timeline_slots: nil, updated_at: stamped_at)
      end

      described_class.call(station:)

      expect(playlists.map { |playlist| playlist.reload.timeline_slots }).to all(be_present)
      expect(playlists.map { |playlist| playlist.reload.updated_at }).to eq([ stamped_at, stamped_at ])
    end

    it "matches the live digest after an on-air media destroy" do
      station = wiring_station
      screen = wired_screen(station, ip: "192.168.33.182")
      kept = create(:media_asset, :ready, :with_png_file)
      gone = create(:media_asset, :ready, :with_png_file)
      playlists = cover_horizon(station)
      playlists.each do |playlist|
        add_slot(playlist, screen, asset: kept)
        add_slot(playlist, screen, asset: gone, offset_seconds: 30)
      end
      persist_ready_slots(playlists)
      gone.destroy!

      payload = described_class.call(station:)
      live = Agent::ScreenTimelines.call(station:)

      expect(payload[:screens].first[:stream_port]).to be_present
      expect(live.digests_by_screen_id[screen.id]).to be_present
      expect(station.stream_channels.pluck(:timeline_digest)).to eq([ live.digests_by_screen_id[screen.id] ])
    end
  end

  def persist_ready_slots(playlists)
    playlists.each do |playlist|
      playlist.update!(fingerprint: "ready", timeline_slots: Agent::ScreenTimelines.slots_by_screen_id(playlist))
    end
  end

  def sql_during
    statements = []
    callback = lambda { |*, payload| statements << payload[:sql] }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    statements
  end
end
