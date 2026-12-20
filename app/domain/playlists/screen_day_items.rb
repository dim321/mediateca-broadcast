# frozen_string_literal: true

module Playlists
  # Reads the station's stored daily playlist and keeps items assigned to one screen.
  # Does not generate airtime or enqueue regeneration.
  class ScreenDayItems < BaseService
    Result = Data.define(:playlist, :items, :media_assets)

    def initialize(screen:, date:, media_asset_id: nil)
      @screen = screen
      @date = date
      @media_asset_id = media_asset_id.presence&.to_i
    end

    def call
      playlist = screen.station.playlists.current.find_by(for_date: date)
      items = items_for(playlist)
      Result.new(playlist: playlist, items: filtered(items), media_assets: media_assets_for(items))
    end

    private

    attr_reader :screen, :date, :media_asset_id

    def items_for(playlist)
      return [] unless playlist

      playlist.items
        .includes(:media_asset)
        .joins(:playlist_item_screens)
        .where(playlist_item_screens: { screen_id: screen.id })
        .order(:position)
        .to_a
    end

    def filtered(items)
      return items unless media_asset_id

      items.select { |item| item.media_asset_id == media_asset_id }
    end

    def media_assets_for(items)
      items.map(&:media_asset).uniq(&:id).sort_by(&:id)
    end
  end
end
