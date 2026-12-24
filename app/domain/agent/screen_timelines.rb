# frozen_string_literal: true

module Agent
  class ScreenTimelines < BaseService
    Result = Data.define(:complete, :digests_by_screen_id)

    def initialize(station:)
      @station = station
    end

    def call
      dates = Playlists::EnqueueRegen.horizon_dates(station)
      playlists = load_playlists(dates)
      Result.new(
        complete: dates.all? { |date| playlists.any? { |playlist| playlist.for_date == date } },
        digests_by_screen_id: digests_for(playlists)
      )
    end

    private

    attr_reader :station

    def load_playlists(dates)
      station.playlists.current.where(for_date: dates)
        .includes(items: [ :screens, { media_asset: [ { file_attachment: :blob }, { broadcast_file_attachment: :blob } ] } ])
        .order(:for_date, :id)
        .to_a
    end

    def digests_for(playlists)
      station.screens.select { |screen| ScreenWiring.wired?(screen) }.each_with_object({}) do |screen, digests|
        digest = digest_for(slots_for(screen, playlists))
        digests[screen.id] = digest if digest
      end
    end

    def slots_for(screen, playlists)
      playlists.flat_map { |playlist| slots_from(playlist, screen) }
        .sort_by { |slot|
          [
            slot[:for_date],
            slot[:offset_ms] || (slot[:offset_seconds] * 1000),
            slot[:media_id],
            slot[:duration_ms] || (slot[:duration_seconds] * 1000),
            slot[:starts_at].to_s
          ]
        }
    end

    def slots_from(playlist, screen)
      playlist.items.sort_by(&:position).filter_map do |item|
        next unless item.screens.any? { |candidate| candidate.id == screen.id }
        next unless item.media_asset.broadcast_delivery_attachment

        slot = { for_date: playlist.for_date.iso8601, offset_seconds: item.offset_seconds }
        slot[:offset_ms] = item.offset_ms if item.millisecond_timing?
        slot[:starts_at] = item.starts_at_from(playlist.broadcast_day_starts_at)
        slot[:duration_seconds] = item.duration_seconds
        slot[:duration_ms] = item.duration_ms if item.millisecond_timing?
        slot[:media_id] = item.media_asset_id
        slot
      end
    end

    def digest_for(slots)
      return if slots.empty?

      Digest::SHA256.hexdigest(JSON.generate(slots))
    end
  end
end
