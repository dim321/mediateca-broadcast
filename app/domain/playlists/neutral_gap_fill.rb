# frozen_string_literal: true

module Playlists
  class NeutralGapFill
    def self.call(clips:, window_seconds:)
      new(clips: clips, window_seconds: window_seconds).call
    end

    def initialize(clips:, window_seconds:)
      @clips = Array(clips)
      @window_ms = window_seconds.to_i
    end

    def call
      return [] if window_ms <= 0 || ranked.empty?

      remaining = window_ms
      index = 0
      placed = []
      while remaining.positive?
        choice = next_fit(index, remaining)
        break unless choice

        placed << choice.fetch(:clip)
        remaining -= duration_ms_for(choice.fetch(:clip))
        index = choice.fetch(:next_index)
      end
      placed
    end

    private

    attr_reader :clips, :window_ms

    def ranked
      @ranked ||= clips.sort_by { |clip| [ -duration_ms_for(clip), clip[:position].to_i ] }
    end

    def next_fit(start_index, remaining)
      ranked.size.times do |offset|
        idx = (start_index + offset) % ranked.size
        clip = ranked[idx]
        duration = duration_ms_for(clip)
        next if duration <= 0 || duration > remaining

        return { clip: clip, next_index: (idx + 1) % ranked.size }
      end
      nil
    end

    def duration_ms_for(clip)
      clip[:duration_ms].presence || clip[:duration_seconds].to_i * 1000
    end
  end
end
