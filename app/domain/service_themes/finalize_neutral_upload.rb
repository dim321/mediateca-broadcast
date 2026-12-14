# frozen_string_literal: true

module ServiceThemes
  # After a neutral-folder upload finishes processing, mark the asset verified
  # and place it into the theme folder, then refresh the admin show page.
  #
  # Claim+validate+place share one locked transaction. Callers that need
  # durability under parallel uploads should go through FinalizeNeutralUploadJob
  # so transient lock/ready failures retry instead of leaving orphans.
  class FinalizeNeutralUpload < BaseService
    INTENT_KEY = "service_theme_auto_place"

    def initialize(media_asset:)
      @media_asset = media_asset
    end

    def call
      return if media_asset.metadata[INTENT_KEY].blank?
      return unless media_asset.content_type_neutral?
      return unless media_asset.broadcast_ready?
      return if media_asset.uploaded_by.blank?

      result = claim_validate_and_place!
      return if result.blank?

      item = result.fetch(:item)
      BroadcastFolderChange.call(
        theme: result.fetch(:theme),
        rotation: item.rotation,
        added_item: item,
        notice: I18n.t("admin.service_themes.clip_placed")
      )
      item
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked
      raise
    rescue MediaAssets::Error, ArgumentError => e
      Rails.logger.info("Neutral auto-place skipped for MediaAsset##{media_asset.id}: #{e.message}")
      nil
    end

    private

    attr_reader :media_asset

    def claim_validate_and_place!
      MediaAsset.transaction do
        media_asset.lock!
        media_asset.reload

        intent = media_asset.metadata[INTENT_KEY]
        next if intent.blank?

        theme = ServiceTheme.find_by(id: intent["theme_id"])
        role = intent["role"].to_s
        next if theme.blank? || role != "neutral"
        next unless media_asset.content_type_neutral?
        next unless media_asset.broadcast_ready?

        user = media_asset.uploaded_by
        next if user.blank?

        media_asset.update!(metadata: media_asset.metadata.except(INTENT_KEY))
        MediaAssets::MarkContentValidated.call(media_asset: media_asset, user: user)
        item = PlaceValidatedClip.call(theme: theme, role: :neutral, media_asset: media_asset)
        { theme: theme, item: item }
      end
    end
  end
end
