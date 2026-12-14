# frozen_string_literal: true

module ServiceThemes
  class PlaceValidatedClip < BaseService
    def initialize(theme:, role:, media_asset:)
      @theme = theme
      @role = role
      @media_asset = media_asset
    end

    def call
      rotation = theme.rotation_for(role)
      raise ArgumentError, "unknown service theme role #{role.inspect}" if rotation.blank?
      unless theme.accepts_content_kind?(media_asset.content_kind)
        raise MediaAssets::Error, I18n.t("service_themes.errors.wrong_medium")
      end
      raise MediaAssets::Error, I18n.t("media_assets.content_validation.not_validated") unless placeable?

      # Serialize creates so assign_position cannot collide on (rotation_id, position)
      # when several neutral uploads finish processing at once.
      item = rotation.with_lock do
        rotation.rotation_items.create!(
          media_asset: media_asset,
          display_duration_seconds: media_asset.duration_seconds
        )
      end
      Playlists::EnqueueRegen.from_rotation(rotation)
      item
    end

    private

    attr_reader :theme, :role, :media_asset

    def placeable?
      expected = ServiceTheme.content_type_for_role(role)
      media_asset.content_validated? &&
        expected.present? &&
        media_asset.content_type == expected &&
        media_asset.organization_id == theme.organization_id
    end
  end
end
