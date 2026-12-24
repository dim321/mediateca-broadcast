# frozen_string_literal: true

namespace :media do
  desc "Enqueue duration_ms backfill for ready video and audio missing measured duration"
  task enqueue_missing_duration_probes: :environment do
    Media::EnqueueMissingBroadcastProbesJob.perform_later
    puts "Enqueued Media::EnqueueMissingBroadcastProbesJob"
  end
end
