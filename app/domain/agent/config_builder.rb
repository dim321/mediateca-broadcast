# frozen_string_literal: true

module Agent
  class ConfigBuilder < BaseService
    def initialize(station:)
      @station = station
    end

    def call
      timelines = timelines_for_config
      ports = StreamChannels::Reconcile.call(
        station:,
        digests_by_screen_id: timelines.digests_by_screen_id,
        horizon_complete: timelines.complete
      )
      build_payload(ports)
    end

    private

    attr_reader :station

    def timelines_for_config
      return ScreenTimelines.digests_from_stored_slots(station:, playlists: horizon_playlists) if stored_slots_ready?

      ScreenTimelines.call(station:).tap { backfill_current_slots! }
    end

    def stored_slots_ready?
      horizon_playlists.all? { |playlist| !playlist.timeline_slots.nil? && playlist.fingerprint.present? }
    end

    def backfill_current_slots!
      horizon_playlists.each do |playlist|
        next unless playlist.timeline_slots.nil? || playlist.fingerprint.nil?

        Playlist.current.where(id: playlist.id).update_all(
          timeline_slots: ScreenTimelines.slots_by_screen_id(playlist)
        )
      end
    end

    def horizon_playlists
      @horizon_playlists ||= station.playlists.current
        .where(for_date: Playlists::EnqueueRegen.horizon_dates(station))
        .order(:for_date, :id)
        .to_a
    end

    def iana_time_zone
      stored = station.location.time_zone
      ActiveSupport::TimeZone[stored]&.tzinfo&.identifier.presence || stored
    rescue ArgumentError, TZInfo::InvalidTimezoneIdentifier
      stored
    end

    def build_payload(ports_by_screen_id)
      payload = {
        station_id: station.id,
        offline_cache_hours: station.offline_cache_hours,
        time_zone: iana_time_zone,
        operating_hours: station.location.operating_hours,
        screens: station.screens.order(:id).map { |screen| screen_payload(screen, ports_by_screen_id) }
      }
      payload[:tv_monitor] = tv_monitor_payload if station.tv_monitor
      payload
    end

    def tv_monitor_payload
      monitor = station.tv_monitor
      {
        health_interval_seconds: monitor.health_interval_seconds,
        auto_restart_when_not_playing: monitor.auto_restart_when_not_playing,
        telemetry_interval_seconds: monitor.telemetry_interval_seconds
      }
    end

    def screen_payload(screen, ports_by_screen_id)
      payload = {
        id: screen.id,
        name: screen.name,
        orientation: screen.orientation
      }
      payload[:device_kind] = screen.device_kind if screen.device_kind.present?
      return payload unless ScreenWiring.wired?(screen)

      payload[:adb_serial] = ScreenWiring.adb_serial(screen)
      mac = ScreenWiring.mac(screen)
      payload[:mac] = mac if mac
      port = ports_by_screen_id[screen.id]
      payload[:stream_port] = port if port
      payload
    end
  end
end
