# frozen_string_literal: true

module ServiceThemes
  # Runs after a neutral auto-upload becomes ready. Retries until the asset is
  # broadcast-ready and claim+place commits — parallel processing used to leave
  # ready-but-unverified orphans when a one-shot after_commit finalize failed.
  class FinalizeNeutralUploadJob < ApplicationJob
    class NotReadyYet < StandardError; end
    class StillPending < StandardError; end

    queue_as :default

    retry_on NotReadyYet, wait: 2.seconds, attempts: 15
    retry_on StillPending, wait: 2.seconds, attempts: 10
    retry_on ActiveRecord::Deadlocked, wait: 1.second, attempts: 5
    retry_on ActiveRecord::RecordNotUnique, wait: 1.second, attempts: 5

    def perform(media_asset_id)
      media_asset = MediaAsset.find_by(id: media_asset_id)
      return if media_asset.blank?

      intent = media_asset.metadata[FinalizeNeutralUpload::INTENT_KEY]
      return if intent.blank?
      return if already_done?(media_asset, intent)

      raise NotReadyYet unless media_asset.broadcast_ready?

      FinalizeNeutralUpload.call(media_asset: media_asset)

      media_asset.reload
      return if media_asset.metadata[FinalizeNeutralUpload::INTENT_KEY].blank?
      return if already_done?(media_asset, intent)

      raise StillPending
    end

    private

    def already_done?(media_asset, intent)
      return false unless media_asset.content_validated?

      theme = ServiceTheme.find_by(id: intent["theme_id"])
      return false if theme.blank?

      theme.neutral_rotation.rotation_items.exists?(media_asset_id: media_asset.id)
    end
  end
end
