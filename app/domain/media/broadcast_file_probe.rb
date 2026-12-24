# frozen_string_literal: true

module Media
  # Persists a compact ffprobe of an already-attached broadcast_file into
  # MediaAsset#metadata["broadcast_file"] without re-encoding or purging.
  class BroadcastFileProbe < BaseService
    class Error < StandardError; end
    class MissingBroadcastFile < Error; end
    class ProbeFailed < Error; end

    ProbeResult = Data.define(:fields, :duration_ms, :duration_seconds)

    METADATA_KEY = "broadcast_file"
    USABLE_KEYS = %w[width height].freeze

    def initialize(media_asset)
      @media_asset = media_asset
    end

    def call
      raise MissingBroadcastFile, "MediaAsset #{@media_asset.id} has no broadcast_file" unless @media_asset.broadcast_file.attached?

      probe = extract_from_blob(@media_asset.broadcast_file.blob)
      persist!(probe)
      probe.fields
    end

    class << self
      def present?(media_asset)
        probe = metadata_probe(media_asset)
        return false if probe.blank?

        USABLE_KEYS.all? { |key| probe[key].present? }
      end

      def needed?(media_asset)
        media_asset.video? && media_asset.broadcast_file.attached? && !present?(media_asset)
      end

      def duration_needed?(media_asset)
        media_asset.video? && media_asset.broadcast_file.attached? && media_asset.duration_ms.nil?
      end

      def fields_from_path(path)
        probe_from_path(path).fields
      end

      def probe_from_path(path)
        result = MetadataExtractor.call(path, declared_content_type: "video/mp2t")
        fields = MetadataExtractor.broadcast_file_fields(result.metadata)
        unless usable?(fields)
          error = result.metadata.is_a?(Hash) ? result.metadata["probe_error"] : nil
          raise ProbeFailed, error.presence || "empty_broadcast_probe"
        end

        ProbeResult.new(
          fields: fields,
          duration_ms: result.duration_ms,
          duration_seconds: result.duration_seconds
        )
      end

      def persist_fields!(media_asset, fields)
        persist_probe!(
          media_asset,
          ProbeResult.new(fields:, duration_ms: nil, duration_seconds: nil)
        )
        fields
      end

      def persist_probe!(media_asset, probe)
        raise ProbeFailed, "empty_broadcast_probe" unless usable?(probe.fields)

        media_asset.reload
        attrs = { metadata: media_asset.metadata.merge(METADATA_KEY => probe.fields) }
        attrs[:duration_ms] = probe.duration_ms unless probe.duration_ms.nil?
        attrs[:duration_seconds] = probe.duration_seconds unless probe.duration_seconds.nil?
        media_asset.update!(attrs)
        probe.fields
      end

      def usable?(fields)
        fields.is_a?(Hash) && USABLE_KEYS.all? { |key| fields[key].present? }
      end

      def metadata_probe(media_asset)
        meta = media_asset.metadata
        return nil unless meta.is_a?(Hash)

        meta[METADATA_KEY]
      end
    end

    private

    def extract_from_blob(blob)
      blob.open(tmpdir: Dir.tmpdir) do |tmpfile|
        self.class.probe_from_path(tmpfile.path)
      end
    end

    def persist!(probe)
      self.class.persist_probe!(@media_asset, probe)
    end
  end
end
