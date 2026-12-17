# frozen_string_literal: true

module Media
  # One-shot / ops backfill: enqueue probe jobs for videos that already have
  # broadcast_file but lack usable metadata["broadcast_file"] (no re-encode).
  class EnqueueMissingBroadcastProbesJob < ApplicationJob
    queue_as :default

    def perform
      MediaAsset.video
        .joins(:broadcast_file_attachment)
        .find_each do |media_asset|
          next unless Media::BroadcastFileProbe.needed?(media_asset)

          Media::BroadcastFileProbeJob.perform_later(media_asset.id)
        end
    end
  end
end
