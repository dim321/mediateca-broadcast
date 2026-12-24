# frozen_string_literal: true

require "tempfile"

class MediaTranscodeJob < ApplicationJob
  queue_as :default

  def perform(media_asset_id)
    media_asset = MediaAsset.find_by(id: media_asset_id)
    return if media_asset.blank? || !media_asset.video?

    if media_asset.broadcast_file.attached?
      ensure_ready_with_probe(media_asset)
      return
    end

    media_asset.update!(processing_status: :processing)

    width, height = Media::TsEncoder.dimensions_from_metadata(media_asset.metadata)
    orientation = media_asset.orientation
    strip_audio = media_asset.strip_audio

    broadcast_probe = nil
    media_asset.file.blob.open(tmpdir: Dir.tmpdir) do |input_file|
      Tempfile.create([ "broadcast", ".ts" ]) do |output_file|
        output_file.close
        Media::TsEncoder.call(
          input_file.path,
          output_file.path,
          width:,
          height:,
          orientation:,
          strip_audio:
        )
        attach_broadcast_file(media_asset, output_file.path)
        broadcast_probe = probe_local_broadcast_file(output_file.path)
      end
    end

    persist_ready!(media_asset, broadcast_probe)
  rescue StandardError => e
    raise if Media::StorageErrors.network?(e)

    handle_failure(media_asset_id, e)
  end

  private

  def ensure_ready_with_probe(media_asset)
    if Media::BroadcastFileProbe.needed?(media_asset) || Media::BroadcastFileProbe.duration_needed?(media_asset)
      begin
        Media::BroadcastFileProbe.call(media_asset)
      rescue Media::BroadcastFileProbe::ProbeFailed => e
        record_probe_error(media_asset, e)
        Media::BroadcastFileProbeJob.perform_later(media_asset.id)
      end
    end

    media_asset.reload
    media_asset.update!(processing_status: :ready) unless media_asset.ready?
  end

  def attach_broadcast_file(media_asset, path)
    File.open(path, "rb") do |output_file|
      media_asset.broadcast_file.attach(
        io: output_file,
        filename: "#{media_asset.file.filename.base}.ts",
        content_type: "video/mp2t"
      )
    end
  end

  def probe_local_broadcast_file(path)
    Media::BroadcastFileProbe.probe_from_path(path)
  rescue Media::BroadcastFileProbe::ProbeFailed
    nil
  end

  def persist_ready!(media_asset, broadcast_probe)
    media_asset.reload
    attrs = { processing_status: :ready }

    if broadcast_probe && Media::BroadcastFileProbe.usable?(broadcast_probe.fields)
      attrs[:metadata] = media_asset.metadata.merge(
        Media::BroadcastFileProbe::METADATA_KEY => broadcast_probe.fields
      )
      attrs[:duration_ms] = broadcast_probe.duration_ms unless broadcast_probe.duration_ms.nil?
      attrs[:duration_seconds] = broadcast_probe.duration_seconds unless broadcast_probe.duration_seconds.nil?
      media_asset.update!(attrs)
      media_asset.reload
      Media::BroadcastFileProbeJob.perform_later(media_asset.id) if
        Media::BroadcastFileProbe.duration_needed?(media_asset)
      return
    end

    media_asset.update!(attrs)
    Media::BroadcastFileProbeJob.perform_later(media_asset.id)
  end

  def record_probe_error(media_asset, error)
    media_asset.reload
    media_asset.update!(
      metadata: media_asset.metadata.merge(
        Media::BroadcastFileProbe::METADATA_KEY => {
          "probe_error" => error.message,
          "probe_error_class" => error.class.name
        }
      )
    )
  end

  def handle_failure(media_asset_id, error)
    media_asset = MediaAsset.find_by(id: media_asset_id)
    return if media_asset.blank?

    # Encode may have attached .ts before a later step failed — keep delivery ready
    # and only surface a probe/metadata gap via the dedicated probe job.
    if media_asset.broadcast_file.attached?
      media_asset.reload
      media_asset.update!(
        processing_status: :ready,
        metadata: media_asset.metadata.merge(
          "transcode_warning" => error.message,
          "transcode_warning_class" => error.class.name
        )
      )
      if Media::BroadcastFileProbe.needed?(media_asset) ||
          Media::BroadcastFileProbe.duration_needed?(media_asset)
        Media::BroadcastFileProbeJob.perform_later(media_asset.id)
      end
      return
    end

    media_asset.update!(
      processing_status: :failed,
      metadata: media_asset.metadata.merge(
        "transcode_error" => error.message,
        "transcode_error_class" => error.class.name
      )
    )
  end
end
