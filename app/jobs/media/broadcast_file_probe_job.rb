# frozen_string_literal: true

module Media
  # Re-probes an attached broadcast_file and writes metadata["broadcast_file"].
  # Used after a flaky post-encode probe and for legacy backfill (no purge).
  class BroadcastFileProbeJob < ApplicationJob
    queue_as :default

    retry_on Media::BroadcastFileProbe::ProbeFailed, wait: :polynomially_longer, attempts: 5

    def perform(media_asset_id)
      media_asset = MediaAsset.find_by(id: media_asset_id)
      return if media_asset.blank?
      return unless Media::BroadcastFileProbe.needed?(media_asset)

      Media::BroadcastFileProbe.call(media_asset)
    rescue Media::BroadcastFileProbe::MissingBroadcastFile
      # Attachment disappeared between enqueue and run — nothing to do.
      nil
    end
  end
end
