# frozen_string_literal: true

module Media
  # Persists a compact ffprobe of an already-attached broadcast_file into
  # MediaAsset#metadata["broadcast_file"] without re-encoding or purging.
  class BroadcastFileProbe < BaseService
    class Error < StandardError; end
    class MissingBroadcastFile < Error; end
    class ProbeFailed < Error; end

    METADATA_KEY = "broadcast_file"
    USABLE_KEYS = %w[width height].freeze

    def initialize(media_asset)
      @media_asset = media_asset
    end

    def call
      raise MissingBroadcastFile, "MediaAsset #{@media_asset.id} has no broadcast_file" unless @media_asset.broadcast_file.attached?

      fields = extract_from_blob(@media_asset.broadcast_file.blob)
      persist!(fields)
      fields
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

      def fields_from_path(path)
        result = MetadataExtractor.call(path, declared_content_type: "video/mp2t")
        fields = MetadataExtractor.broadcast_file_fields(result.metadata)
        return fields if usable?(fields)

        error = result.metadata.is_a?(Hash) ? result.metadata["probe_error"] : nil
        raise ProbeFailed, error.presence || "empty_broadcast_probe"
      end

      def persist_fields!(media_asset, fields)
        raise ProbeFailed, "empty_broadcast_probe" unless usable?(fields)

        media_asset.reload
        media_asset.update!(
          metadata: media_asset.metadata.merge(METADATA_KEY => fields)
        )
        fields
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
        self.class.fields_from_path(tmpfile.path)
      end
    end

    def persist!(fields)
      self.class.persist_fields!(@media_asset, fields)
    end
  end
end
