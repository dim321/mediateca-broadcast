# frozen_string_literal: true

module Playlists
  class PackageFromPlaylists < BaseService
    # Inserts a pre-serialized JSON fragment into JSON.generate output verbatim
    # so the entries array is serialized once (for both ETag and response body).
    class RawJson
      def initialize(json)
        @json = json
      end

      def to_json(*)
        @json
      end
    end

    class SerializedPackage
      attr_reader :etag, :entries_json

      def initialize(etag:, generated_at:, valid_until:, entries:, entries_json:)
        @etag = etag
        @generated_at = generated_at
        @valid_until = valid_until
        @entries = entries
        @entries_json = entries_json
      end

      def body
        @body ||= begin
          envelope = {
            version: etag,
            etag: etag,
            generated_at: generated_at,
            valid_until: valid_until,
            entries: RawJson.new(entries_json),
            screen_map: screen_map
          }
          JSON.generate(envelope)
        end
      end

      def to_h
        {
          version: etag,
          etag: etag,
          generated_at: generated_at,
          valid_until: valid_until,
          entries: entries,
          screen_map: screen_map
        }
      end

      private

      attr_reader :generated_at, :valid_until, :entries

      def screen_map
        @screen_map ||= entries.each_with_index.with_object({}) do |(entry, index), map|
          screen_ids = entry[:screen_ids] || entry["screen_ids"]
          screen_ids.each { |screen_id| (map[screen_id.to_s] ||= []) << index }
        end
      end
    end

    def self.call_serialized(...)
      new(...).call_serialized
    end

    def initialize(station:, now: Time.current)
      @station = station
      @now = now
    end

    def call
      call_serialized.to_h
    end

    def call_serialized
      @media_urls = {}

      dates = EnqueueRegen.horizon_dates(station)
      playlists = load_playlists(dates)
      missing = dates - playlists.map(&:for_date)
      EnqueueRegen.call(station_ids: [ station.id ], dates: missing) if missing.any?

      entries = playlists.flat_map { |playlist| entries_for(playlist) }
      entries_json = JSON.generate(entries)
      etag = Digest::SHA256.hexdigest(entries_json)

      SerializedPackage.new(
        etag: etag,
        generated_at: now.iso8601,
        valid_until: (now + station.offline_cache_hours.hours).iso8601,
        entries: entries,
        entries_json: entries_json
      )
    end

    private

    attr_reader :station, :now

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
      attachment = item.media_asset.broadcast_delivery_attachment
      return unless attachment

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
      payload[:media] = {
        id: item.media_asset_id,
        url: media_url(attachment),
        mime_type: attachment.blob.content_type
      }
      payload
    end

    def media_url(attachment)
      key = media_url_cache_key(attachment)
      return @media_urls[key] if @media_urls.key?(key)

      @media_urls[key] = Agent::BroadcastMediaUrl.call(attachment, station:)
    end

    def media_url_cache_key(attachment)
      blob = attachment.blob
      attachment_record = attachment.respond_to?(:attachment) ? attachment.attachment : attachment
      attachment_id = attachment_record.id if attachment_record.respond_to?(:id)
      attachment_name = attachment.name if attachment.respond_to?(:name)
      variation_key = attachment.variation.key if attachment.respond_to?(:variation)

      [
        attachment.class.name,
        attachment_id,
        attachment_name,
        blob.id,
        blob.key,
        blob.service_name,
        blob.filename.to_s,
        blob.content_type,
        variation_key
      ]
    end
  end
end
