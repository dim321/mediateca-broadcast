# frozen_string_literal: true

module Playlists
  class PurgeExpiredJob < ApplicationJob
    queue_as :default

    BATCH_SIZE = 20
    DATE_RETENTION = 14.days
    # Longer than ResolvePlayEvent::SUPERSEDED_WINDOW so a late play event still
    # finds the version the station was playing. Horizon generation can stamp
    # generated_at days before for_date, so retention follows for_date.
    SUPERSEDED_RETENTION = ResolvePlayEvent::SUPERSEDED_WINDOW + 1.day

    def perform
      purge_stale_superseded
      purge_expired_dates
    end

    private

    def purge_stale_superseded
      cutoff = Time.current.to_date - SUPERSEDED_RETENTION
      purge_in_batches(
        Playlist.superseded.where("generated_at IS NULL OR for_date < ?", cutoff)
      )
    end

    def purge_expired_dates
      cutoff = Time.current.to_date - DATE_RETENTION
      purge_in_batches(Playlist.where(for_date: ...cutoff))
    end

    def purge_in_batches(scope)
      loop do
        ids = scope.order(:id).limit(BATCH_SIZE).pluck(:id)
        break if ids.empty?

        # Items and item screens go with ON DELETE CASCADE; skip AR destroy.
        Playlist.where(id: ids).delete_all
      end
    end
  end
end
