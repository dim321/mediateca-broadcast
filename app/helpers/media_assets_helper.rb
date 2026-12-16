# frozen_string_literal: true

module MediaAssetsHelper
  def media_asset_source_link(media_asset)
    return "—" unless media_asset.file.attached?

    link_to(media_asset.file.filename.to_s, media_asset_path(media_asset), class: "link link-hover")
  end

  def playable_for_validation?(media_asset)
    return false unless media_asset.ready?

    return media_asset.broadcast_file.attached? if media_asset.video?

    true
  end

  def media_asset_validation_label(media_asset)
    key = media_asset.content_validated? ? "validated" : "not_validated"
    I18n.t("media_assets.content_validation.#{key}")
  end

  def media_asset_validation_filter_options
    %w[validated not_validated].map do |key|
      [ I18n.t("media_assets.content_validation.#{key}"), key ]
    end
  end

  def media_asset_status_filter_options
    MediaAsset.processing_statuses.keys.map do |key|
      [ t("enums.media_asset.processing_status.#{key}"), key ]
    end
  end

  def media_asset_content_type_filter_options
    MediaAsset.content_types.keys.map do |key|
      [ t("media_assets.index.content_types.#{key}"), key ]
    end
  end

  def media_asset_visibility_filter_options
    MediaAsset.visibilities.keys.map do |key|
      [ t("media_assets.index.visibilities.#{key}"), key ]
    end
  end

  def media_assets_filtered?
    query = params[:q]
    return false unless query.respond_to?(:except)

    query.except(:s, "s").values.flatten.any?(&:present?)
  end

  def media_asset_broadcast_cell(media_asset)
    if media_asset.broadcast_file.attached?
      link_to(
        media_asset.broadcast_file.filename.to_s,
        rails_blob_path(media_asset.broadcast_file, disposition: :attachment),
        class: "link link-hover"
      )
    else
      media_asset_broadcast_placeholder(media_asset)
    end
  end

  def media_asset_broadcast_label(media_asset)
    if media_asset.broadcast_file.attached?
      media_asset.broadcast_file.filename.to_s
    else
      media_asset_broadcast_placeholder(media_asset)
    end
  end

  def media_asset_broadcast_placeholder(media_asset)
    return t("media_assets.index.broadcast_na") unless media_asset.video?

    if media_asset.pending? || media_asset.processing?
      t("media_assets.index.broadcast_processing")
    else
      media_asset.processing_status.to_s.humanize
    end
  end

  def media_asset_select_label(media_asset)
    source = media_asset.file.attached? ? media_asset.file.filename.to_s : "—"
    "#{source} · #{media_asset_broadcast_label(media_asset)} · #{media_asset_validation_label(media_asset)}"
  end

  # Admin media library: persisted Media::MetadataExtractor probe of broadcast_file.
  def media_asset_broadcast_probe_summary(media_asset)
    probe = media_asset.metadata.is_a?(Hash) ? media_asset.metadata["broadcast_file"] : nil
    return t("admin.media_assets.broadcast_probe.absent") if probe.blank?

    width = probe["width"]
    height = probe["height"]
    sar = probe["sample_aspect_ratio"].presence
    dar = probe["display_aspect_ratio"].presence
    return t("admin.media_assets.broadcast_probe.absent") if width.blank? && height.blank? && sar.blank? && dar.blank?

    parts = []
    if width.present? && height.present?
      parts << t("admin.media_assets.broadcast_probe.dimensions", width: width, height: height)
    end
    parts << t("admin.media_assets.broadcast_probe.sar", value: sar) if sar.present?
    parts << t("admin.media_assets.broadcast_probe.dar", value: dar) if dar.present?
    safe_join(parts, tag.br)
  end
end
