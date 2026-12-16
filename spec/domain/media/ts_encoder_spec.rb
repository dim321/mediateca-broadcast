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

  describe ".portrait_canvas?" do
    it "is true for portrait orientation even when the source is landscape" do
      expect(described_class.portrait_canvas?(:portrait, 1920, 1080)).to be(true)
      expect(described_class.portrait_canvas?("portrait", 610, 1080)).to be(true)
    end

    it "is false for landscape orientation even when the source is vertical" do
      expect(described_class.portrait_canvas?(:landscape, 1080, 1920)).to be(false)
    end

    it "falls back to source geometry when orientation is omitted" do
      expect(described_class.portrait_canvas?(nil, 1080, 1920)).to be(true)
      expect(described_class.portrait_canvas?(nil, 1920, 1080)).to be(false)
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
    it "keeps the landscape 1080p-height scale by default for landscape sources" do
      expect(described_class.video_filter).to eq(described_class::LANDSCAPE_VF)
      expect(described_class.video_filter(width: 1920, height: 1080)).to eq(described_class::LANDSCAPE_VF)
      expect(described_class::LANDSCAPE_VF).to include("setsar=1")
    end

    it "uses a 1080x1920 padded canvas for portrait sources" do
      expect(described_class.video_filter(width: 1080, height: 1920)).to eq(described_class::PORTRAIT_VF)
      expect(described_class::PORTRAIT_VF).to include("scale=1080:1920")
      expect(described_class::PORTRAIT_VF).to include("pad=1080:1920")
    end

    it "forces the portrait canvas for portrait orientation with a landscape source" do
      filter = described_class.video_filter(width: 1920, height: 1080, orientation: :portrait)

      expect(filter).to eq(described_class::PORTRAIT_VF)
      expect(filter).to include("setsar=1")
      expect(filter).to include("scale=1080:1920")
      expect(filter).to include("pad=1080:1920")
    end

    it "keeps the landscape filter when orientation is landscape" do
      filter = described_class.video_filter(width: 1080, height: 1920, orientation: :landscape)

      expect(filter).to eq(described_class::LANDSCAPE_VF)
      expect(filter).to include("setsar=1")
    end

    it "writes square SAR when a portrait source is smaller than the canvas" do
      filter = described_class.video_filter(width: 720, height: 1280)

      expect(filter).to eq(described_class::PORTRAIT_VF)
      expect(filter).to include("setsar=1")
      expect(filter).to include("scale=1080:1920")
      expect(filter).to include("pad=1080:1920")
    end

    it "writes square SAR when the portrait frame is already 1080x1920" do
      filter = described_class.video_filter(width: 1080, height: 1920)

      expect(filter).to eq(described_class::PORTRAIT_VF)
      expect(filter).to include("setsar=1")
      expect(filter).not_to include("transpose")
      expect(filter).not_to include("crop=")
    end
  end

  describe ".call" do
    let(:success_status) { instance_double(Process::Status, success?: true) }
    let(:ffmpeg_argv) { [] }

    before do
      allow(File).to receive_messages(exist?: true, size: 1)
      allow(Open3).to receive(:capture3) do |*argv|
        ffmpeg_argv.replace(argv)
        [ "", "", success_status ]
      end
    end

    it "passes the portrait filter into ffmpeg when source is vertical" do
      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 720, height: 1280)

      expect(Open3).to have_received(:capture3)
      expect(ffmpeg_argv).to include("-vf", described_class::PORTRAIT_VF)
      expect(ffmpeg_argv[ffmpeg_argv.index("-vf") + 1]).to include("setsar=1")
    end

    it "passes square SAR into ffmpeg when the portrait frame is already 1080x1920" do
      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 1080, height: 1920)

      expect(ffmpeg_argv).to include("-vf", described_class::PORTRAIT_VF)
      expect(ffmpeg_argv[ffmpeg_argv.index("-vf") + 1]).to include("setsar=1")
      expect(ffmpeg_argv[ffmpeg_argv.index("-vf") + 1]).not_to include("transpose")
    end

    it "forces the portrait filter for portrait orientation with a landscape source" do
      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 1920, height: 1080, orientation: :portrait)

      expect(ffmpeg_argv).to include("-vf", described_class::PORTRAIT_VF)
      expect(ffmpeg_argv[ffmpeg_argv.index("-vf") + 1]).to include("setsar=1")
    end

    it "passes the landscape filter into ffmpeg when source is horizontal" do
      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 1920, height: 1080)

      expect(Open3).to have_received(:capture3)
      expect(ffmpeg_argv).to include("-vf", described_class::LANDSCAPE_VF)
      expect(ffmpeg_argv[ffmpeg_argv.index("-vf") + 1]).to include("setsar=1")
    end

    it "passes the landscape filter when orientation is landscape" do
      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 1080, height: 1920, orientation: :landscape)

      expect(ffmpeg_argv).to include("-vf", described_class::LANDSCAPE_VF)
      expect(ffmpeg_argv[ffmpeg_argv.index("-vf") + 1]).to include("setsar=1")
    end

    it "drops audio when strip_audio is true" do
      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 1080, height: 1920, strip_audio: true)

      expect(ffmpeg_argv).to include("-an")
      expect(ffmpeg_argv).not_to include("-c:a")
    end

    it "keeps AAC audio when strip_audio is false" do
      described_class.call("/tmp/in.mp4", "/tmp/out.ts", width: 1080, height: 1920, strip_audio: false)

      expect(ffmpeg_argv).to include("-c:a", "aac")
      expect(ffmpeg_argv).not_to include("-an")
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
