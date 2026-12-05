# frozen_string_literal: true

module Agent
  class RecordTelemetry < BaseService
    DEVICE_KINDS = %w[tv mediabox].freeze

    def initialize(station:, payload:)
      @station = station
      @payload = payload.deep_stringify_keys
    end

    def call
      reported_at = Time.iso8601(payload.fetch("reported_at").to_s)
      station_row = payload.fetch("station")
      screen_rows = payload.fetch("screens")
      raise ArgumentError, "screens must be an array" unless screen_rows.is_a?(Array)

      result = :recorded
      Station.transaction do
        station.lock!
        existing = station.reload.telemetry_snapshot
        if existing && existing.reported_at > reported_at
          result = :stale
          next
        end

        write_station(reported_at, station_row, ignored_ids_for(screen_rows))
        write_screens(reported_at, screen_rows)
      end
      result
    end

    private

    attr_reader :station, :payload

    def write_station(reported_at, row, ignored_ids)
      snapshot = station.telemetry_snapshot || station.build_telemetry_snapshot
      snapshot.update!(
        reported_at: reported_at,
        uptime_seconds: integer!(row.fetch("uptime_seconds")),
        package_etag: row.fetch("package_etag", "").to_s,
        broadcast_ok: boolean!(row.fetch("broadcast_ok")),
        ignored_screen_ids: ignored_ids,
        agent_version: optional_string(row, "agent_version"),
        broadcast_error: nullable_string(row["broadcast_error"]),
        disk_free_bytes: optional_integer(row, "disk_free_bytes"),
        cache_ready_count: optional_integer(row, "cache_ready_count"),
        cache_wanted_count: optional_integer(row, "cache_wanted_count")
      )
    end

    def write_screens(reported_at, rows)
      kept_ids = []
      rows.each do |row|
        screen = station.screens.find_by(id: row.fetch("screen_id"))
        next unless screen

        kept_ids << screen.id
        snapshot = ScreenTelemetrySnapshot.find_or_initialize_by(screen:)
        snapshot.update!(
          station: station,
          reported_at: reported_at,
          reachable: boolean!(row.fetch("reachable")),
          agent_ok: boolean!(row.fetch("agent_ok")),
          playing: boolean!(row.fetch("playing")),
          url: row.fetch("url", "").to_s,
          wakefulness: row.fetch("wakefulness", "").to_s,
          stream_port: integer!(row.fetch("stream_port", 0)),
          broadcast_clients: integer!(row.fetch("broadcast_clients", 0)),
          last_error: nullable_string(row["last_error"]),
          buffer_ms: optional_integer(row, "buffer_ms"),
          device_kind: optional_device_kind(row)
        )
      end
      station.screen_telemetry_snapshots.where.not(screen_id: kept_ids).delete_all
    end

    def ignored_ids_for(rows)
      known = station.screens.where(id: rows.map { |row| row["screen_id"] }).ids
      rows.filter_map { |row| Integer(row.fetch("screen_id")) unless known.include?(Integer(row.fetch("screen_id"))) }
    end

    def boolean!(value)
      return value if value == true || value == false

      raise ArgumentError, "expected boolean"
    end

    def integer!(value)
      Integer(value)
    end

    def optional_integer(row, key)
      return unless row.key?(key)
      return if row[key].nil?

      Integer(row[key])
    end

    def optional_string(row, key)
      return unless row.key?(key)
      return if row[key].nil?

      row[key].to_s
    end

    def optional_device_kind(row)
      return unless row.key?("device_kind")
      return if row["device_kind"].nil?

      value = row["device_kind"].to_s
      raise ArgumentError, "device_kind_invalid" unless DEVICE_KINDS.include?(value)

      value
    end

    def nullable_string(value)
      return if value.nil?

      value.to_s
    end
  end
end
