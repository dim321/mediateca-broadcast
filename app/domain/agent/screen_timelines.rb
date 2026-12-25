# frozen_string_literal: true

module Agent
  class ScreenTimelines < BaseService
    Result = Data.define(:complete, :digests_by_screen_id)

    def self.slots_by_screen_id(playlist)
      new(station: playlist.station).slots_by_screen_id(playlist)
    end

    def self.digests_from_stored_slots(station:, playlists: nil)
      new(station:).digests_from_stored_slots(playlists)
    end

    def initialize(station:)
      @station = station
    end

    def call
      dates = Playlists::EnqueueRegen.horizon_dates(station)
      playlists = load_playlists(dates)
      Result.new(
        complete: horizon_complete?(dates, playlists),
        digests_by_screen_id: digests_for(playlists)
      )
    end

    def slots_by_screen_id(playlist)
      load_playlist_items(playlist)
      station.screens.each_with_object({}) do |screen, slots|
        screen_slots = slots_from(playlist, screen)
        slots[screen.id.to_s] = screen_slots if screen_slots.any?
      end
    end

    def digests_from_stored_slots(playlists = nil)
      dates = Playlists::EnqueueRegen.horizon_dates(station)
      playlists ||= station.playlists.current.where(for_date: dates).order(:for_date, :id).to_a
      Result.new(
        complete: horizon_complete?(dates, playlists),
        digests_by_screen_id: stored_digests_for(playlists)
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

    def load_playlist_items(playlist)
      return if playlist.items.loaded? && playlist.items.all? { |item| item.association(:screens).loaded? }

      playlist.items.includes(:screens, media_asset: [ { file_attachment: :blob }, { broadcast_file_attachment: :blob } ]).load
    end

    def horizon_complete?(dates, playlists)
      dates.all? { |date| playlists.any? { |playlist| playlist.for_date == date } }
    end

    def digests_for(playlists)
      wired_screens.each_with_object({}) do |screen, digests|
        digest = digest_for(slots_for(screen, playlists))
        digests[screen.id] = digest if digest
      end
    end

    def stored_digests_for(playlists)
      wired_screens.each_with_object({}) do |screen, digests|
        digest = digest_for(stored_slots_for(screen, playlists))
        digests[screen.id] = digest if digest
      end
    end

    def wired_screens
      station.screens.select { |screen| ScreenWiring.wired?(screen) }
    end

    def slots_for(screen, playlists)
      sort_slots(playlists.flat_map { |playlist| slots_from(playlist, screen) })
    end

    def stored_slots_for(screen, playlists)
      sort_slots(playlists.flat_map { |playlist| stored_slots_from(playlist, screen) })
    end

    def slots_from(playlist, screen)
      playlist.items.sort_by(&:position).filter_map do |item|
        next unless item.screens.any? { |candidate| candidate.id == screen.id }
        next unless item.media_asset.broadcast_delivery_attachment

        slot_for(playlist, item)
      end
    end

    def stored_slots_from(playlist, screen)
      Array(playlist.timeline_slots&.[](screen.id.to_s)).map { |slot| canonical_slot(slot) }
    end

    def slot_for(playlist, item)
      slot = { for_date: playlist.for_date.iso8601, offset_seconds: item.offset_seconds }
      slot[:offset_ms] = item.offset_ms if item.millisecond_timing?
      slot[:starts_at] = item.starts_at_from(playlist.broadcast_day_starts_at)
      slot[:duration_seconds] = item.duration_seconds
      slot[:duration_ms] = item.duration_ms if item.millisecond_timing?
      slot[:media_id] = item.media_asset_id
      slot
    end

    def canonical_slot(slot)
      raw = slot.to_h.transform_keys(&:to_sym)
      canonical = { for_date: raw[:for_date], offset_seconds: raw[:offset_seconds] }
      canonical[:offset_ms] = raw[:offset_ms] if raw.key?(:offset_ms)
      canonical[:starts_at] = raw[:starts_at]
      canonical[:duration_seconds] = raw[:duration_seconds]
      canonical[:duration_ms] = raw[:duration_ms] if raw.key?(:duration_ms)
      canonical[:media_id] = raw[:media_id]
      canonical
    end

    def sort_slots(slots)
      slots.sort_by { |slot|
        [
          slot[:for_date],
          slot[:offset_ms] || (slot[:offset_seconds] * 1000),
          slot[:media_id],
          slot[:duration_ms] || (slot[:duration_seconds] * 1000),
          slot[:starts_at].to_s
        ]
      }
    end

    def digest_for(slots)
      return if slots.empty?

      Digest::SHA256.hexdigest(JSON.generate(slots))
    end
  end
end
