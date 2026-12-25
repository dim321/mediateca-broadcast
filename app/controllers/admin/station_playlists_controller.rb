# frozen_string_literal: true

module Admin
  class StationPlaylistsController < Admin::BaseController
    PLAYLIST_NEAR_NOW_WINDOW = 1.minute

    def show
      @station = Station.includes(:location).find(params[:station_id])
      @playlist_date = playlist_date_for(@station)
      @playlist = @station.playlists.current.find_by(for_date: @playlist_date)
      @playlist_items = playlist_items_for_display(@playlist)
      @playlist_has_items = @playlist&.items&.exists? || false
    end

    private

    def playlist_date_for(station)
      Date.iso8601(params[:date].to_s)
    rescue Date::Error, ArgumentError
      Time.current.in_time_zone(station.location.time_zone).to_date
    end

    def playlist_items_for_display(playlist)
      return [] unless playlist

      scope = playlist.items.includes(:media_asset, :screens).order(:position)
      near_now_playlist_items(scope, playlist).to_a
    end

    def near_now_playlist_items(scope, playlist)
      anchor = playlist.broadcast_day_starts_at
      return scope.none unless anchor

      now = Time.current
      window_start_offset = ((now - PLAYLIST_NEAR_NOW_WINDOW) - anchor).to_i
      window_end_offset = ((now + PLAYLIST_NEAR_NOW_WINDOW) - anchor).to_i

      scope.where(
        "playlist_items.offset_seconds < ? AND playlist_items.offset_seconds + playlist_items.duration_seconds > ?",
        window_end_offset,
        window_start_offset
      )
    end
  end
end
