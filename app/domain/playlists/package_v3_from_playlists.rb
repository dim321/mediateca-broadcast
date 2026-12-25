# frozen_string_literal: true

module Playlists
  class PackageV3FromPlaylists < BaseService
    class SerializedPackage
      attr_reader :etag

      def initialize(etag:, generated_at:, valid_until:, catalog:, entries:)
        @etag = etag
        @generated_at = generated_at
        @valid_until = valid_until
        @catalog = catalog
        @entries = entries
      end

      def body
        @body ||= JSON.generate(to_h)
      end

      def to_h
        {
          version: etag,
          etag: etag,
          generated_at: generated_at,
          valid_until: valid_until,
          catalog: catalog,
          entries: entries
        }
      end

      private

      attr_reader :generated_at, :valid_until, :catalog, :entries
    end

    def self.call_serialized(...)
      new(...).call_serialized
    end

    def self.call_unclipped(...)
      new(...).call_unclipped
    end

    def self.clip(entries:, catalog:, now:)
      kept = entries.select { |entry| unfinished_entry?(entry, now) }
      media_ids = kept.map { |entry| entry[:media_id] || entry["media_id"] }.uniq.sort
      rows = catalog.index_by { |row| row[:id] || row["id"] }
      { entries: kept, catalog: media_ids.map { |media_id| rows.fetch(media_id) } }
    end

    def self.unfinished_entry?(entry, now)
      starts_at = entry[:starts_at] || entry["starts_at"]
      return false if starts_at.blank?

      duration_ms = entry[:duration_ms] || entry["duration_ms"]
      duration_seconds = entry[:duration_seconds] || entry["duration_seconds"]
      duration = duration_ms.to_i.positive? ? Rational(duration_ms, 1000) : duration_seconds
      Time.iso8601(starts_at) + duration > now
    end

    def initialize(station:, now: Time.current)
      @station = station
      @now = now
    end

    def call
      call_serialized.to_h
    end

    def call_unclipped
      unclipped = unclipped_projection
      {
        etag: unclipped.fetch(:etag),
        catalog: unclipped.fetch(:catalog),
        entries: unclipped.fetch(:entries)
      }
    end

    def call_serialized
      unclipped = unclipped_projection
      entries = unclipped.fetch(:entries).select { |entry| unfinished?(entry) }
      catalog = catalog_for(entries)

      SerializedPackage.new(
        etag: unclipped.fetch(:etag),
        generated_at: now.iso8601,
        valid_until: (now + station.offline_cache_hours.hours).iso8601,
        catalog: catalog,
        entries: entries
      )
    end

    private

    attr_reader :station, :now

    def unclipped_projection
      @catalog_rows = {}

      dates = EnqueueRegen.horizon_dates(station)
      playlists = load_playlists(dates)
      missing = dates - playlists.map(&:for_date)
      EnqueueRegen.call(station_ids: [ station.id ], dates: missing) if missing.any?

      entries = playlists.flat_map { |playlist| entries_for(playlist) }
      catalog = catalog_for(entries)
      {
        etag: Digest::SHA256.hexdigest(JSON.generate(catalog: catalog, entries: entries)),
        catalog: catalog,
        entries: entries
      }
    end

    def load_playlists(dates)
      station.playlists.current.where(for_date: dates)
        .includes(items: [ :screens, { media_asset: [ { file_attachment: :blob }, { broadcast_file_attachment: :blob } ] } ])
        .order(:for_date, :id)
        .to_a
    end

    def entries_for(playlist)
      playlist.items.sort_by(&:position).filter_map { |item| entry_payload(playlist, item) }
    end

    def entry_payload(playlist, item)
      row = catalog_row(item.media_asset)
      return unless row

      anchor = playlist.broadcast_day_starts_at
      payload = {
        for_date: playlist.for_date.iso8601,
        broadcast_day_starts_at: anchor&.iso8601,
        position: item.position,
        offset_seconds: item.offset_seconds
      }
      payload[:offset_ms] = item.offset_ms if item.millisecond_timing?
      payload[:starts_at] = item.starts_at_from(anchor)
      payload[:duration_seconds] = item.duration_seconds
      payload[:duration_ms] = item.duration_ms if item.millisecond_timing?
      payload[:source_kind] = item.source_kind
      payload[:media_plan_id] = item.media_plan_id
      payload[:screen_ids] = item.screens.map(&:id).sort
      payload[:media_id] = item.media_asset_id
      payload
    end

    def catalog_row(asset)
      return @catalog_rows[asset.id] if @catalog_rows.key?(asset.id)

      @catalog_rows[asset.id] = build_catalog_row(asset)
    end

    def build_catalog_row(asset)
      attachment = asset.broadcast_delivery_attachment
      return unless attachment

      url = Agent::BroadcastMediaUrl.call(attachment, station:)
      mime_type = attachment.blob.content_type
      return if url.blank? || mime_type.blank?

      { id: asset.id, url: url, mime_type: mime_type }
    end

    def catalog_for(entries)
      entries.map { |entry| entry[:media_id] }.uniq.sort.map { |media_id| @catalog_rows.fetch(media_id) }
    end

    def unfinished?(entry)
      self.class.unfinished_entry?(entry, now)
    end
  end
end
