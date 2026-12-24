# frozen_string_literal: true

require "rails_helper"

RSpec.describe Media::MetadataExtractor do
  describe ".call" do
    it "keeps PNG classified as image even when ffprobe reports a video stream" do
      path = Rails.root.join("spec/fixtures/files/1x1.png").to_s

      result = described_class.call(path, declared_content_type: "image/png")

      expect(result.refined_content_kind).to eq("image")
    end

    it "stores millisecond duration without truncating the packing value" do
      payload = {
        "format" => { "format_name" => "mpegts", "duration" => "10.040" },
        "streams" => [
          {
            "codec_type" => "video",
            "codec_name" => "h264",
            "width" => 1080,
            "height" => 1920
          }
        ]
      }.to_json
      allow(Open3).to receive(:capture3).and_return([ payload, "", instance_double(Process::Status, success?: true) ])

      result = described_class.call("/tmp/broadcast.ts", declared_content_type: "video/mp2t")

      expect(result.duration_seconds).to eq(10)
      expect(result.duration_ms).to eq(10_040)
    end

    it "persists width, height, SAR, and DAR from the video stream" do
      payload = {
        "format" => { "format_name" => "mpegts", "duration" => "12.0" },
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
      }.to_json
      allow(Open3).to receive(:capture3).and_return([ payload, "", instance_double(Process::Status, success?: true) ])

      result = described_class.call("/tmp/broadcast.ts", declared_content_type: "video/mp2t")

      expect(result.duration_seconds).to eq(12)
      expect(result.metadata["streams"]).to eq([
        {
          "codec_type" => "video",
          "codec_name" => "h264",
          "width" => 1080,
          "height" => 1920,
          "sample_aspect_ratio" => "1:1",
          "display_aspect_ratio" => "9:16"
        }
      ])
    end
  end

  describe ".broadcast_file_fields" do
    it "keeps only geometry fields from the first video stream" do
      metadata = {
        "streams" => [
          { "codec_type" => "audio", "codec_name" => "aac" },
          {
            "codec_type" => "video",
            "codec_name" => "h264",
            "width" => 1080,
            "height" => 1920,
            "sample_aspect_ratio" => "1:1",
            "display_aspect_ratio" => "9:16"
          }
        ]
      }

      expect(described_class.broadcast_file_fields(metadata)).to eq(
        "width" => 1080,
        "height" => 1920,
        "sample_aspect_ratio" => "1:1",
        "display_aspect_ratio" => "9:16"
      )
    end

    it "returns an empty hash when there is no video stream" do
      expect(described_class.broadcast_file_fields("streams" => [])).to eq({})
      expect(described_class.broadcast_file_fields(nil)).to eq({})
    end
  end
end
