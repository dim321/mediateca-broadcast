# frozen_string_literal: true

module Media
  # Re-probes an attached broadcast_file and writes metadata["broadcast_file"].
  # Used after a flaky post-encode probe and for legacy backfill (no purge).
  # Also fills missing measured duration_ms for geometry-complete video and ready audio.
  class BroadcastFileProbeJob < ApplicationJob
    queue_as :default

    retry_on Media::BroadcastFileProbe::ProbeFailed, wait: :polynomially_longer, attempts: 5

    def perform(media_asset_id)
      media_asset = MediaAsset.find_by(id: media_asset_id)
      return if media_asset.blank?

      if media_asset.video?
        probe_video(media_asset)
      elsif media_asset.audio?
        probe_audio(media_asset)
      end
    rescue Media::BroadcastFileProbe::MissingBroadcastFile
      # Attachment disappeared between enqueue and run — nothing to do.
      nil
    end

    private

    def probe_video(media_asset)
      return unless Media::BroadcastFileProbe.needed?(media_asset) ||
        Media::BroadcastFileProbe.duration_needed?(media_asset)

      Media::BroadcastFileProbe.call(media_asset)
      media_asset.reload
      raise Media::BroadcastFileProbe::ProbeFailed, "empty_broadcast_duration" if
        Media::BroadcastFileProbe.duration_needed?(media_asset)
    end

    def probe_audio(media_asset)
      return unless media_asset.ready? && media_asset.file.attached? && media_asset.duration_ms.nil?

      media_asset.file.blob.open(tmpdir: Dir.tmpdir) do |tmpfile|
        result = Media::MetadataExtractor.call(tmpfile.path, declared_content_type: media_asset.file.content_type)
        if result.duration_ms.nil? || probe_error?(result)
          error = probe_error?(result) ? result.metadata["probe_error"] : "empty_audio_duration"
          raise Media::BroadcastFileProbe::ProbeFailed, error
        end

        media_asset.update!(
          duration_ms: result.duration_ms,
          duration_seconds: result.duration_seconds
        )
      end
    end

    def probe_error?(result)
      result.metadata.is_a?(Hash) && result.metadata["probe_error"].present?
    end
  end
end
