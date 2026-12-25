# frozen_string_literal: true

module Playlists
  # Unclipped v2/v3 package cache. Validity and ETag can be read without the
  # payload column. Misses take a station-scoped session advisory lock so one
  # live horizon build publishes the row.
  class PackageSnapshot < BaseService
    NAMESPACE = 874_203
    VALIDITY_COLUMNS = %i[id station_id api_version validity_key etag created_at updated_at].freeze

    Result = Data.define(:etag, :validity_key, :payload, :api_version)

    def self.validity(station:, api_version:)
      new(station:, api_version:).validity
    end

    def self.serialized_package(station:, snapshot:, now: Time.current)
      case snapshot.api_version
      when "v2" then v2_package(station:, snapshot:, now:)
      when "v3" then v3_package(station:, snapshot:, now:)
      else
        raise ArgumentError, "unsupported api_version: #{snapshot.api_version}"
      end
    end

    def self.v2_package(station:, snapshot:, now:)
      payload = snapshot.payload
      PackageFromPlaylists::SerializedPackage.new(
        etag: snapshot.etag,
        generated_at: now.iso8601,
        valid_until: (now + station.offline_cache_hours.hours).iso8601,
        entries: payload.fetch("entries"),
        entries_json: payload.fetch("entries_json")
      )
    end

    def self.v3_package(station:, snapshot:, now:)
      clipped = PackageV3FromPlaylists.clip(
        entries: snapshot.payload.fetch("entries"),
        catalog: snapshot.payload.fetch("catalog"),
        now: now
      )
      PackageV3FromPlaylists::SerializedPackage.new(
        etag: snapshot.etag,
        generated_at: now.iso8601,
        valid_until: (now + station.offline_cache_hours.hours).iso8601,
        catalog: clipped.fetch(:catalog),
        entries: clipped.fetch(:entries)
      )
    end

    def initialize(station:, api_version:, now: Time.current)
      @station = station
      @api_version = api_version.to_s
      @now = now
    end

    def call
      enqueue_missing_horizon!
      snapshot = valid_snapshot(load_payload: true)
      return result_from(snapshot) if snapshot

      with_snapshot_lock do
        enqueue_missing_horizon!
        existing = valid_snapshot(load_payload: true)
        next result_from(existing) if existing

        publish_live_snapshot
      end
    end

    def validity
      enqueue_missing_horizon!
      snapshot = valid_snapshot(load_payload: false)
      snapshot && result_from(snapshot)
    end

    private

    attr_reader :station, :api_version, :now

    def enqueue_missing_horizon!
      missing = horizon_dates - current_playlists.map(&:for_date)
      EnqueueRegen.call(station_ids: [ station.id ], dates: missing) if missing.any?
    end

    def valid_snapshot(load_payload:)
      snapshot = load_snapshot(load_payload:)
      return unless snapshot

      forget_horizon!
      snapshot if snapshot.validity_key == current_validity_key
    end

    def load_snapshot(load_payload:)
      scope = StationPackageSnapshot.where(station_id: station.id, api_version: api_version)
      scope = scope.select(VALIDITY_COLUMNS) unless load_payload
      scope.first
    end

    def publish_live_snapshot
      key_before = current_validity_key
      live = build_live
      forget_horizon!
      key_after = current_validity_key
      persist_snapshot!(live, key_after) if key_after == key_before
      Result.new(
        etag: live.fetch(:etag),
        validity_key: key_after,
        payload: live.fetch(:payload),
        api_version: api_version
      )
    end

    def persist_snapshot!(live, validity_key)
      stamped_at = Time.current
      StationPackageSnapshot.upsert(
        {
          station_id: station.id,
          api_version: api_version,
          validity_key: validity_key,
          etag: live.fetch(:etag),
          payload: live.fetch(:payload),
          created_at: stamped_at,
          updated_at: stamped_at
        },
        unique_by: %i[station_id api_version]
      )
    end

    def build_live
      case api_version
      when "v2" then build_v2
      when "v3" then build_v3
      else
        raise ArgumentError, "unsupported api_version: #{api_version}"
      end
    end

    def build_v2
      package = PackageFromPlaylists.call_serialized(station: station, now: now)
      {
        etag: package.etag,
        payload: {
          "entries_json" => package.entries_json,
          "entries" => JSON.parse(package.entries_json)
        }
      }
    end

    def build_v3
      live = PackageV3FromPlaylists.call_unclipped(station: station, now: now)
      {
        etag: live.fetch(:etag),
        payload: {
          "catalog" => jsonable(live.fetch(:catalog)),
          "entries" => jsonable(live.fetch(:entries))
        }
      }
    end

    def jsonable(value)
      JSON.parse(JSON.generate(value))
    end

    def current_validity_key
      @current_validity_key ||= JSON.generate(validity_payload)
    end

    def forget_horizon!
      @current_playlists = nil
      @current_validity_key = nil
    end

    def validity_payload
      by_date = current_playlists.index_by(&:for_date)
      {
        "horizon_dates" => horizon_dates.map(&:iso8601),
        "playlists" => horizon_dates.map { |date| playlist_marker(by_date[date], date) },
        "offline_cache_hours" => station.offline_cache_hours,
        "time_zone" => station.location.time_zone,
        "signing_bucket" => Agent::BroadcastMediaUrl.signing_bucket(now).iso8601
      }
    end

    def playlist_marker(playlist, date)
      if playlist
        {
          "for_date" => date.iso8601,
          "id" => playlist.id,
          "version" => playlist.version,
          "fingerprint" => playlist.fingerprint,
          "updated_at" => playlist.updated_at.utc.iso8601(6)
        }
      else
        { "for_date" => date.iso8601, "missing" => true }
      end
    end

    def horizon_dates
      EnqueueRegen.horizon_dates(station)
    end

    def current_playlists
      @current_playlists ||= station.playlists.current
        .where(for_date: horizon_dates)
        .select(:id, :station_id, :for_date, :version, :fingerprint, :updated_at)
        .order(:for_date, :id)
        .to_a
    end

    def with_snapshot_lock
      connection = ApplicationRecord.connection
      connection.execute(advisory_sql("pg_advisory_lock"))
      yield
    ensure
      connection.execute(advisory_sql("pg_advisory_unlock"))
    end

    def advisory_sql(function)
      ApplicationRecord.sanitize_sql_array(
        [ "SELECT #{function}(?, ?)", NAMESPACE, station.id ]
      )
    end

    def result_from(snapshot)
      Result.new(
        etag: snapshot.etag,
        validity_key: snapshot.validity_key,
        payload: snapshot.has_attribute?(:payload) ? snapshot.payload : nil,
        api_version: snapshot.api_version
      )
    end
  end
end
