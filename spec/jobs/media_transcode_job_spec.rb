# frozen_string_literal: true

require "fileutils"
require "rails_helper"

RSpec.describe MediaTranscodeJob, type: :job do
  include ActiveJob::TestHelper

  let(:organization) { create(:organization) }
  let(:user) { create(:user, organization: organization) }

  before { ActiveJob::Base.queue_adapter = :test }

  it "attaches a broadcast file and marks a video ready" do
    asset = create_video_asset
    allow(Media::TsEncoder).to receive(:call) do |_input_path, output_path, **_kwargs|
      FileUtils.cp(Rails.root.join("spec/fixtures/files/broadcast.ts"), output_path)
    end

    described_class.perform_now(asset.id)

    asset.reload
    expect(asset).to be_ready
    expect(asset.broadcast_file).to be_attached
    expect(asset.broadcast_file.content_type).to eq("video/mp2t")
  end

  it "stores broadcast_file probe fields in metadata after encode" do
    asset = create_video_asset
    allow(Media::TsEncoder).to receive(:call) do |_input_path, output_path, **_kwargs|
      FileUtils.cp(Rails.root.join("spec/fixtures/files/broadcast.ts"), output_path)
    end
    allow(Media::MetadataExtractor).to receive(:call).and_return(
      Media::MetadataExtractor::Result.new(
        duration_seconds: 10,
        duration_ms: 10_040,
        metadata: {
          "streams" => [
            {
              "codec_type" => "video",
              "codec_name" => "h264",
              "width" => 1080,
              "height" => 1920,
              "sample_aspect_ratio" => "1:1",
              "display_aspect_ratio" => "9:16"
            }
          ]
        },
        refined_content_kind: "video"
      )
    )

    described_class.perform_now(asset.id)

    expect(asset.reload.metadata["broadcast_file"]).to eq(
      "width" => 1080,
      "height" => 1920,
      "sample_aspect_ratio" => "1:1",
      "display_aspect_ratio" => "9:16"
    )
    expect(asset.duration_ms).to eq(10_040)
    expect(asset.duration_seconds).to eq(10)
  end

  it "passes asset orientation and strip_audio into the encoder" do
    asset = create_video_asset(
      orientation: :landscape,
      strip_audio: false,
      metadata: {
        "streams" => [
          { "codec_type" => "video", "codec_name" => "h264", "width" => 1920, "height" => 1080 }
        ]
      }
    )
    allow(Media::TsEncoder).to receive(:call) do |_input_path, output_path, **_kwargs|
      FileUtils.cp(Rails.root.join("spec/fixtures/files/broadcast.ts"), output_path)
    end

    described_class.perform_now(asset.id)

    expect(Media::TsEncoder).to have_received(:call).with(
      kind_of(String),
      kind_of(String),
      width: 1920,
      height: 1080,
      orientation: "landscape",
      strip_audio: false
    )
  end

  it "defaults strip_audio true and portrait orientation for a new video asset" do
    asset = create_video_asset(
      metadata: {
        "streams" => [
          { "codec_type" => "video", "codec_name" => "h264", "width" => 1080, "height" => 1920 }
        ]
      }
    )
    allow(Media::TsEncoder).to receive(:call) do |_input_path, output_path, **_kwargs|
      FileUtils.cp(Rails.root.join("spec/fixtures/files/broadcast.ts"), output_path)
    end

    described_class.perform_now(asset.id)

    expect(Media::TsEncoder).to have_received(:call).with(
      kind_of(String),
      kind_of(String),
      width: 1080,
      height: 1920,
      orientation: "portrait",
      strip_audio: true
    )
  end

  it "leaves non-video assets ready without transcoding" do
    asset = create(:media_asset, :with_png_file, :ready, organization: organization, uploaded_by: user)
    allow(Media::TsEncoder).to receive(:call)

    described_class.perform_now(asset.id)

    asset.reload
    expect(asset).to be_ready
    expect(asset.broadcast_file).not_to be_attached
    expect(Media::TsEncoder).not_to have_received(:call)
  end

  it "does not mark the asset failed on the first storage timeout" do
    asset = create_video_asset
    clear_enqueued_jobs
    allow(MediaAsset).to receive(:find_by).with(id: asset.id).and_return(asset)
    allow(asset.file.blob).to receive(:open).and_raise(
      Errno::ETIMEDOUT, "user specified timeout for 192.168.1.14:9010"
    )

    expect { described_class.perform_now(asset.id) }.to have_enqueued_job(described_class)
    expect(asset.reload).not_to be_failed
  end

  it "marks the asset failed with transcode error metadata when encoding fails" do
    asset = create_video_asset
    allow(Media::TsEncoder).to receive(:call).and_raise(Media::TsEncoder::EncodingError, "encoder failed")

    described_class.perform_now(asset.id)

    asset.reload
    expect(asset).to be_failed
    expect(asset.metadata).to include(
      "transcode_error" => "encoder failed",
      "transcode_error_class" => "Media::TsEncoder::EncodingError"
    )
    expect(asset.broadcast_file).not_to be_attached
  end

  it "reprobes an already attached broadcast_file without re-encoding" do
    asset = create_video_asset
    asset.broadcast_file.attach(
      io: File.open(Rails.root.join("spec/fixtures/files/broadcast.ts")),
      filename: "source.ts",
      content_type: "video/mp2t"
    )
    asset.update!(processing_status: :ready, metadata: {})
    allow(Media::TsEncoder).to receive(:call)
    allow(Media::BroadcastFileProbe).to receive(:call) do |media_asset|
      media_asset.update!(
        metadata: media_asset.metadata.merge(
          "broadcast_file" => {
            "width" => 1080,
            "height" => 1920,
            "sample_aspect_ratio" => "1:1",
            "display_aspect_ratio" => "9:16"
          }
        )
      )
    end

    described_class.perform_now(asset.id)

    expect(Media::TsEncoder).not_to have_received(:call)
    expect(Media::BroadcastFileProbe).to have_received(:call)
    expect(asset.reload.metadata["broadcast_file"]).to include("width" => 1080, "height" => 1920)
    expect(asset.broadcast_file).to be_attached
  end

  it "reprobes a geometry-complete broadcast_file when duration_ms is missing" do
    asset = create_video_asset
    asset.broadcast_file.attach(
      io: File.open(Rails.root.join("spec/fixtures/files/broadcast.ts")),
      filename: "source.ts",
      content_type: "video/mp2t"
    )
    asset.update!(
      processing_status: :ready,
      metadata: { "broadcast_file" => { "width" => 1080, "height" => 1920 } }
    )
    allow(Media::TsEncoder).to receive(:call)
    allow(Media::BroadcastFileProbe).to receive(:call) do |media_asset|
      media_asset.update!(duration_ms: 10_040)
    end

    described_class.perform_now(asset.id)

    expect(Media::BroadcastFileProbe).to have_received(:call)
    expect(asset.reload.duration_ms).to eq(10_040)
  end

  it "stays ready and enqueues probe retry when post-encode probe is empty" do
    asset = create_video_asset
    allow(Media::TsEncoder).to receive(:call) do |_input_path, output_path, **_kwargs|
      FileUtils.cp(Rails.root.join("spec/fixtures/files/broadcast.ts"), output_path)
    end
    allow(Media::BroadcastFileProbe).to receive(:probe_from_path)
      .and_raise(Media::BroadcastFileProbe::ProbeFailed, "ffprobe_failed")
    clear_enqueued_jobs

    described_class.perform_now(asset.id)

    asset.reload
    expect(asset).to be_ready
    expect(asset.broadcast_file).to be_attached
    expect(asset.metadata["broadcast_file"]).to be_blank
    expect(Media::BroadcastFileProbeJob).to have_been_enqueued.with(asset.id)
  end

  it "enqueues a duration probe when encode writes geometry without duration_ms" do
    asset = create_video_asset
    allow(Media::TsEncoder).to receive(:call) do |_input_path, output_path, **_kwargs|
      FileUtils.cp(Rails.root.join("spec/fixtures/files/broadcast.ts"), output_path)
    end
    allow(Media::BroadcastFileProbe).to receive(:probe_from_path).and_return(
      Media::BroadcastFileProbe::ProbeResult.new(
        fields: { "width" => 1080, "height" => 1920 },
        duration_ms: nil,
        duration_seconds: nil
      )
    )
    clear_enqueued_jobs

    described_class.perform_now(asset.id)

    expect(asset.reload).to be_ready
    expect(asset.duration_ms).to be_nil
    expect(Media::BroadcastFileProbeJob).to have_been_enqueued.with(asset.id)
  end

  private

  def create_video_asset(metadata: {}, orientation: :portrait, strip_audio: true)
    asset = build(
      :media_asset,
      organization: organization,
      uploaded_by: user,
      metadata: metadata,
      orientation: orientation,
      strip_audio: strip_audio
    )
    asset.file.attach(
      io: StringIO.new("source video"),
      filename: "source.mp4",
      content_type: "video/mp4"
    )
    asset.save!
    asset
  end
end
