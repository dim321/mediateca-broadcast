# frozen_string_literal: true

module ServiceThemes
  # After a neutral-folder upload finishes processing, mark the asset verified
  # and place it into the theme folder, then refresh the admin show page.
  class FinalizeNeutralUpload < BaseService
    INTENT_KEY = "service_theme_auto_place"

    def initialize(media_asset:)
      @media_asset = media_asset
    end

    def call
      intent = media_asset.metadata[INTENT_KEY]
      return if intent.blank?

      theme = ServiceTheme.find_by(id: intent["theme_id"])
      role = intent["role"].to_s
      return if theme.blank? || role != "neutral"
      return unless media_asset.content_type_neutral?
      return unless media_asset.broadcast_ready?

      user = media_asset.uploaded_by
      return if user.blank?

      return unless claim_intent!

      item = nil
      MediaAsset.transaction do
        MediaAssets::MarkContentValidated.call(media_asset: media_asset, user: user)
        item = PlaceValidatedClip.call(theme: theme, role: :neutral, media_asset: media_asset)
      end

      BroadcastFolderChange.call(
        theme: theme,
        rotation: item.rotation,
        added_item: item,
        notice: I18n.t("admin.service_themes.clip_placed")
      )
      item
    rescue MediaAssets::Error, ActiveRecord::RecordInvalid, ArgumentError => e
      Rails.logger.info("Neutral auto-place skipped for MediaAsset##{media_asset.id}: #{e.message}")
      nil
    end

    private

    attr_reader :media_asset

    def claim_intent!
      media_asset.with_lock do
        media_asset.reload
        return false if media_asset.metadata[INTENT_KEY].blank?

        media_asset.update!(metadata: media_asset.metadata.except(INTENT_KEY))
        true
      end
    end
  end
end
