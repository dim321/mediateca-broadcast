# frozen_string_literal: true

module Playlists
  class NeutralPicker
    def initialize(rotation:, strategy:, station:, for_date:, min_seconds: nil)
      @rotation = rotation
      @strategy = strategy.to_s
      @station = station
      @for_date = for_date.to_date
      @min_seconds = min_seconds
      @cursor = 0
      @sequence = build_sequence
    end

    def take(count)
      return [] if sequence.empty? || count.to_i <= 0

      Array.new(count) { next_pick }
    end

    def eligible_picks
      rotation.ordered_items.filter_map.with_index do |item, index|
        next unless eligible?(item)

        pick_for(item).merge(position: index)
      end
    end

    private

    attr_reader :rotation, :strategy, :station, :for_date, :min_seconds, :sequence

    def next_pick
      item = sequence[@cursor % sequence.size]
      @cursor += 1
      pick_for(item)
    end

    def pick_for(item)
      duration_ms = duration_ms_for(item)
      {
        media_asset: item.media_asset,
        duration_ms: duration_ms,
        duration_seconds: [ duration_ms.to_i / 1000, 1 ].max
      }
    end

    def build_sequence
      catalog = rotation.ordered_items.select { |item| eligible?(item) }
      return [] if catalog.empty?

      case strategy
      when "ordered" then catalog
      when "random" then catalog.shuffle(random: rng)
      else
        offset = (for_date - Date.new(1970, 1, 1)).to_i
        catalog.rotate(offset % catalog.size)
      end
    end

    def eligible?(item)
      asset = item.media_asset
      return false unless asset.broadcast_delivery_attachment
      return false unless medium_matches?(asset)

      duration_ms = duration_ms_for(item)
      return false if duration_ms.blank? || duration_ms <= 0
      return false if min_seconds.present? && duration_ms < min_seconds * 1000

      true
    end

    def medium_matches?(asset)
      if station.audio?
        asset.audio?
      else
        !asset.audio?
      end
    end

    def duration_ms_for(item)
      asset = item.media_asset
      if asset.image?
        seconds = item.display_duration_seconds.presence || asset.duration_seconds
        return seconds.to_i * 1000 if seconds.present?

        return
      end

      return asset.duration_ms if asset.duration_ms.present?
      return asset.duration_seconds.to_i * 1000 if asset.duration_seconds.present?

      nil
    end

    def rng
      digest = Digest::SHA256.digest("v1|#{station.id}|#{for_date.iso8601}|#{rotation.id}")
      Random.new(digest[0, 8].unpack1("Q>"))
    end
  end
end
