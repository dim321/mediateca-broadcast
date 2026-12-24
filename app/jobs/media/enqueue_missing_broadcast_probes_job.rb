# frozen_string_literal: true

module Media
  # One-shot / ops backfill: enqueue probe jobs for videos that already have
  # broadcast_file but lack usable geometry or measured duration_ms, and for
  # ready audio missing duration_ms (no re-encode).
  class EnqueueMissingBroadcastProbesJob < ApplicationJob
    queue_as :default

    def perform
      enqueue_video_probes
      enqueue_audio_duration_probes
    end

    private

    def enqueue_video_probes
      MediaAsset.video
        .joins(:broadcast_file_attachment)
        .find_each do |media_asset|
          next unless Media::BroadcastFileProbe.needed?(media_asset) ||
            Media::BroadcastFileProbe.duration_needed?(media_asset)

          Media::BroadcastFileProbeJob.perform_later(media_asset.id)
        end
    end

    def enqueue_audio_duration_probes
      MediaAsset.audio.ready.where(duration_ms: nil).joins(:file_attachment).find_each do |media_asset|
        Media::BroadcastFileProbeJob.perform_later(media_asset.id)
      end
    end
  end
end
