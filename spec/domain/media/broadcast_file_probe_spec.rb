# frozen_string_literal: true

require "rails_helper"

RSpec.describe Media::BroadcastFileProbe do
  let(:organization) { create(:organization) }
  let(:user) { create(:user, organization: organization) }

  def build_video_asset(metadata: {})
    asset = build(
      :media_asset,
      :ready,
      organization: organization,
      uploaded_by: user,
      metadata: metadata
    )
    asset.file.attach(
      io: StringIO.new("source video"),
      filename: "source.mp4",
      content_type: "video/mp4"
    )
    asset.save!
    asset
  end

  describe ".present?" do
    it "is true only when width and height are present" do
      asset = build_video_asset(metadata: { "broadcast_file" => { "width" => 1080, "height" => 1920 } })
      expect(described_class.present?(asset)).to be(true)

      asset_missing = build_video_asset(metadata: { "broadcast_file" => { "probe_error" => "ffprobe_failed" } })
      expect(described_class.present?(asset_missing)).to be(false)

      asset_empty = build_video_asset(metadata: { "broadcast_file" => {} })
      expect(described_class.present?(asset_empty)).to be(false)
    end
  end

  describe ".needed?" do
    it "is true for video with attached broadcast_file and missing usable probe" do
      asset = build_video_asset
      asset.broadcast_file.attach(
        io: File.open(Rails.root.join("spec/fixtures/files/broadcast.ts")),
        filename: "source.ts",
        content_type: "video/mp2t"
      )

      expect(described_class.needed?(asset)).to be(true)
    end
  end

  describe ".fields_from_path" do
    it "returns geometry fields from a successful probe" do
      allow(Media::MetadataExtractor).to receive(:call).and_return(
        Media::MetadataExtractor::Result.new(
          duration_seconds: 10,
          duration_ms: 10_040,
          metadata: {
            "streams" => [
              {
                "codec_type" => "video",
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

      expect(described_class.fields_from_path("/tmp/broadcast.ts")).to eq(
        "width" => 1080,
        "height" => 1920,
        "sample_aspect_ratio" => "1:1",
        "display_aspect_ratio" => "9:16"
      )
    end

    it "raises ProbeFailed when ffprobe yields no video geometry" do
      allow(Media::MetadataExtractor).to receive(:call).and_return(
        Media::MetadataExtractor::Result.new(
          duration_seconds: nil,
          duration_ms: nil,
          metadata: { "probe_error" => "ffprobe_failed" },
          refined_content_kind: "video"
        )
      )

      expect {
        described_class.fields_from_path("/tmp/broadcast.ts")
      }.to raise_error(described_class::ProbeFailed, "ffprobe_failed")
    end
  end

  describe "#call" do
    it "probes the attached broadcast_file and persists metadata without purge" do
      asset = build_video_asset
      asset.broadcast_file.attach(
        io: File.open(Rails.root.join("spec/fixtures/files/broadcast.ts")),
        filename: "source.ts",
        content_type: "video/mp2t"
      )
      blob_id = asset.broadcast_file.blob_id
      allow(described_class).to receive(:probe_from_path).and_return(
        described_class::ProbeResult.new(
          fields: {
            "width" => 1080,
            "height" => 1920,
            "sample_aspect_ratio" => "1:1",
            "display_aspect_ratio" => "9:16"
          },
          duration_ms: 10_040,
          duration_seconds: 10
        )
      )

      described_class.call(asset)

      expect(asset.reload.metadata["broadcast_file"]).to eq(
        "width" => 1080,
        "height" => 1920,
        "sample_aspect_ratio" => "1:1",
        "display_aspect_ratio" => "9:16"
      )
      expect(asset.duration_ms).to eq(10_040)
      expect(asset.duration_seconds).to eq(10)
      expect(asset.broadcast_file).to be_attached
      expect(asset.broadcast_file.blob_id).to eq(blob_id)
    end
  end
end
