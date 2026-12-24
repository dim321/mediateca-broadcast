# frozen_string_literal: true

class ProcessMediaMetadataJob < ApplicationJob
  queue_as :default

  class MissingFile < StandardError; end

  def perform(media_asset_id)
    media_asset = MediaAsset.find_by(id: media_asset_id)
    return if media_asset.blank?

    unless media_asset.file.attached?
      handle_failure(media_asset_id, MissingFile.new("MediaAsset #{media_asset_id} has no attached file"))
      return
    end

    media_asset.update!(processing_status: :processing)

    media_asset.file.blob.open(tmpdir: Dir.tmpdir) do |tmpfile|
      path = tmpfile.path
      result = Media::MetadataExtractor.call(path, declared_content_type: media_asset.file.content_type)
      Media::PreviewGenerator.call(media_asset, path)
      media_asset.reload

      attrs = {
        duration_seconds: result.duration_seconds,
        metadata: media_asset.metadata.merge(result.metadata)
      }
      if result.refined_content_kind.present?
        attrs[:content_kind] = result.refined_content_kind
      end
      kind = attrs.fetch(:content_kind, media_asset.content_kind).to_s
      # Video packing duration comes from the encoded .ts; images have no measured file length.
      attrs[:duration_ms] = kind == MediaAsset.content_kinds[:audio] ? result.duration_ms : nil
      attrs[:processing_status] = kind == MediaAsset.content_kinds[:video] ? :processing : :ready
      media_asset.update!(attrs)
      MediaTranscodeJob.perform_later(media_asset.id) if media_asset.video?
    end
  rescue StandardError => e
    raise if Media::StorageErrors.network?(e)

    handle_failure(media_asset_id, e)
  end

  private

  def handle_failure(media_asset_id, error)
    media_asset = MediaAsset.find_by(id: media_asset_id)
    return if media_asset.blank?

    meta = media_asset.metadata.merge(
      "error" => error.message,
      "error_class" => error.class.name
    )
    media_asset.update!(processing_status: :failed, metadata: meta)
  end
end
