# frozen_string_literal: true

require "rails_helper"

RSpec.describe Media::TsEncoder do
  describe ".portrait_source?" do
    it "is true when height is greater than width" do
      expect(described_class.portrait_source?(1080, 1920)).to be(true)
    end

    it "is false for landscape and square frames" do
      expect(described_class.portrait_source?(1920, 1080)).to be(false)
      expect(described_class.portrait_source?(1080, 1080)).to be(false)
    end

    it "is false when dimensions are missing" do
      expect(described_class.portrait_source?(nil, nil)).to be(false)
      expect(described_class.portrait_source?(0, 1920)).to be(false)
    end
  end

  describe ".dimensions_from_metadata" do
    it "reads the first video stream width and height" do
      metadata = {
        "streams" => [
          { "codec_type" => "audio", "codec_name" => "aac" },
          { "codec_type" => "video", "codec_name" => "h264", "width" => 1080, "height" => 1920 }
        ]
      }

      expect(described_class.dimensions_from_metadata(metadata)).to eq([ 1080, 1920 ])
    end

    it "returns nils when no video stream dimensions exist" do
      expect(described_class.dimensions_from_metadata({})).to eq([ nil, nil ])
      expect(described_class.dimensions_from_metadata(nil)).to eq([ nil, nil ])
    end
  end

  describe ".video_filter" do
    it "keeps the landscape 1080p-height scale by default" do
      expect(described_class.video_filter).to eq(described_class::LANDSCAPE_VF)
      expect(described_class.video_filter(width: 1920, height: 1080)).to eq(described_class::LANDSCAPE_VF)
    end

    it "uses a 1080x1920 padded canvas for portrait sources" do
      expect(described_class.video_filter(width: 1080, height: 1920)).to eq(described_class::PORTRAIT_VF)
      expect(described_class::PORTRAIT_VF).to include("scale=1080:1920")
      expect(described_class::PORTRAIT_VF).to include("pad=1080:1920")
    end
  end

  describe ".call" do
    it "passes the portrait filter into ffmpeg when source is vertical" do
      status = instance_double(Process::Status, success?: true)
      allow(File).to receive(:exist?).and_return(true)
      allow(File).to receive(:size).and_return(1)
      expect(Open3).to receive(:capture3) do |*argv|
        expect(argv).to include("-vf", described_class::PORTRAIT_VF)
        [ "", "", status ]
      end

      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 720, height: 1280)
    end

    it "passes the landscape filter into ffmpeg when source is horizontal" do
      status = instance_double(Process::Status, success?: true)
      allow(File).to receive(:exist?).and_return(true)
      allow(File).to receive(:size).and_return(1)
      expect(Open3).to receive(:capture3) do |*argv|
        expect(argv).to include("-vf", described_class::LANDSCAPE_VF)
        [ "", "", status ]
      end

      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 1920, height: 1080)
    end

    it "raises EncodingError when ffmpeg fails" do
      status = instance_double(Process::Status, success?: false)
      allow(Open3).to receive(:capture3).and_return([ "", "boom", status ])

      expect {
        described_class.call("/tmp/in.mp4", "/tmp/out.ts")
      }.to raise_error(Media::TsEncoder::EncodingError, /ffmpeg failed/)
    end
  end
end
