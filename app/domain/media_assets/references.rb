# frozen_string_literal: true

module MediaAssets
  # Rows that currently point at a media asset, for the operator show page.
  # Order and service-theme rotations are reported as the order or theme,
  # not as a second plain rotation link.
  class References < ServiceObject
    PLAY_LOG_PREVIEW_LIMIT = 25

    THEME_ROTATION_COLUMNS = {
      header_start: :header_start_rotation_id,
      header_end: :header_end_rotation_id,
      welcome: :welcome_rotation_id,
      close: :close_rotation_id,
      neutral: :neutral_rotation_id
    }.freeze

    Entry = Data.define(:kind, :record, :role)
    Result = Data.define(:entries, :play_logs, :play_log_total)

    def initialize(media_asset:)
      @media_asset = media_asset
    end

    def call
      Result.new(entries: catalog_entries, play_logs: play_logs, play_log_total: play_log_total)
    end

    private

    attr_reader :media_asset

    def catalog_entries
      rotation_entries + order_entries + playlist_entries
    end

    def rotation_entries
      ids = rotation_ids
      return [] if ids.empty?

      claimed = AdvertisingOrder.where(rotation_id: ids).pluck(:rotation_id).to_set
      themes = themes_by_rotation_id(ids)
      rotations = Rotation.where(id: ids).index_by(&:id)

      ids.filter_map do |rotation_id|
        next if claimed.include?(rotation_id)

        theme, role = themes[rotation_id]
        if theme
          Entry.new(kind: :service_theme, record: theme, role: role)
        else
          Entry.new(kind: :rotation, record: rotations.fetch(rotation_id), role: nil)
        end
      end
    end

    def order_entries
      scope = AdvertisingOrder.where(media_asset_id: media_asset.id)
      scope = scope.or(AdvertisingOrder.where(rotation_id: rotation_ids)) if rotation_ids.any?

      scope.distinct.order(:id).map { |order| Entry.new(kind: :advertising_order, record: order, role: nil) }
    end

    def playlist_entries
      Playlist.joins(:items)
        .where(playlist_items: { media_asset_id: media_asset.id })
        .includes(:station)
        .distinct
        .order(for_date: :desc, id: :desc)
        .map { |playlist| Entry.new(kind: :playlist, record: playlist, role: nil) }
    end

    def play_logs
      media_asset.play_logs.includes(:screen).order(started_at: :desc, id: :desc).limit(PLAY_LOG_PREVIEW_LIMIT).to_a
    end

    def play_log_total
      media_asset.play_logs.count
    end

    def rotation_ids
      @rotation_ids ||= media_asset.rotation_items.distinct.order(:rotation_id).pluck(:rotation_id)
    end

    def themes_by_rotation_id(ids)
      scope = THEME_ROTATION_COLUMNS.values.reduce(nil) do |relation, column|
        next_relation = ServiceTheme.where(column => ids)
        relation ? relation.or(next_relation) : next_relation
      end

      scope.each_with_object({}) do |theme, map|
        THEME_ROTATION_COLUMNS.each do |role, column|
          rotation_id = theme.public_send(column)
          map[rotation_id] = [ theme, role ] if ids.include?(rotation_id)
        end
      end
    end
  end
end
