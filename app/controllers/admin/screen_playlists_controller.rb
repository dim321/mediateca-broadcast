# frozen_string_literal: true

module Admin
  class ScreenPlaylistsController < Admin::BaseController
    def show
      @screen = Screen.includes(station: :location).find(params[:screen_id])
      @playlist_date = playlist_date
      result = Playlists::ScreenDayItems.call(
        screen: @screen,
        date: @playlist_date,
        media_asset_id: params[:media_asset_id]
      )
      @playlist = result.playlist
      @playlist_items = result.items
      @media_assets = result.media_assets
      @selected_media_asset_id = params[:media_asset_id].presence&.to_i
    end

    private

    def playlist_date
      Date.iso8601(params[:date].to_s)
    rescue Date::Error, ArgumentError
      Time.zone.today
    end
  end
end
