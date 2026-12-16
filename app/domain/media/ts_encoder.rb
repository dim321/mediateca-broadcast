# frozen_string_literal: true

require "open3"

module Media
  class TsEncoder
    class EncodingError < StandardError; end

    LANDSCAPE_HEIGHT = 1080
    PORTRAIT_WIDTH = 1080
    PORTRAIT_HEIGHT = 1920

    # setsar=1 so landscape TVs get an explicit square SAR (avoids N/A SAR).
    LANDSCAPE_VF = [
      "setpts=PTS-STARTPTS",
      "scale=-2:#{LANDSCAPE_HEIGHT}:force_original_aspect_ratio=decrease",
      "setsar=1"
    ].join(",")
    # Portrait placement canvas: always 1080×1920 with square SAR (DAR 9:16).
    # setsar stays when scale/pad do not change the frame. libx264 omits VUI
    # aspect ratio if the input SAR is unset and the picture size is unchanged.
    PORTRAIT_VF = [
      "setpts=PTS-STARTPTS",
      "scale=#{PORTRAIT_WIDTH}:#{PORTRAIT_HEIGHT}:force_original_aspect_ratio=decrease:force_divisible_by=2",
      "pad=#{PORTRAIT_WIDTH}:#{PORTRAIT_HEIGHT}:(ow-iw)/2:(oh-ih)/2",
      "setsar=1"
    ].join(",")

    class << self
      def call(input_path, output_path, width: nil, height: nil, orientation: nil, strip_audio: false)
        _stdout, stderr, status = Open3.capture3(
          *command(input_path, output_path, width:, height:, orientation:, strip_audio:)
        )

        return if status.success? && File.exist?(output_path) && File.size(output_path).positive?

        raise EncodingError, "ffmpeg failed: #{stderr}"
      end

      # First video stream dimensions from MetadataExtractor payload.
      def dimensions_from_metadata(metadata)
        streams = Array(metadata.is_a?(Hash) ? metadata["streams"] : nil)
        video = streams.find { |stream| stream["codec_type"] == "video" && stream["width"].present? && stream["height"].present? }
        return [ nil, nil ] unless video

        [ video["width"].to_i, video["height"].to_i ]
      end

      def portrait_source?(width, height)
        w = width.to_i
        h = height.to_i
        w.positive? && h.positive? && h > w
      end

      # Canvas follows MediaAsset#orientation (upload target), not only source
      # geometry. Portrait → 1080×1920 + setsar=1. Landscape → scale=-2:1080 +
      # setsar=1. Nil orientation falls back to source height > width.
      def video_filter(width: nil, height: nil, orientation: nil)
        portrait_canvas?(orientation, width, height) ? PORTRAIT_VF : LANDSCAPE_VF
      end

      def portrait_canvas?(orientation, width = nil, height = nil)
        case orientation.to_s
        when "portrait" then true
        when "landscape" then false
        else
          portrait_source?(width, height)
        end
      end

      private

      def command(input_path, output_path, width: nil, height: nil, orientation: nil, strip_audio: false)
        [
          "ffmpeg", "-y", "-i", input_path,
          "-vf", video_filter(width:, height:, orientation:),
          "-r", "25",
          "-c:v", "libx264", "-profile:v", "high", "-level:v", "4.1",
          "-g", "25", "-keyint_min", "25", "-sc_threshold", "0", "-pix_fmt", "yuv420p",
          *audio_argv(strip_audio),
          "-f", "mpegts", output_path
        ]
      end

      def audio_argv(strip_audio)
        if strip_audio
          [ "-an" ]
        else
          [ "-c:a", "aac", "-ar", "48000", "-b:a", "128k", "-af", "asetpts=PTS-STARTPTS" ]
        end
      end
    end
  end
end
