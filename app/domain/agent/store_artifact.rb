# frozen_string_literal: true

require "tempfile"

module Agent
  # Screenshot/record bytes stay on PUT /api/agent/uploads (Hub → Active
  # Storage). Direct S3 presign for artifacts is intentionally out of scope.
  #
  # Rack's request body is not a safe attach source: Active Storage (checksum +
  # Marcel identify) and the S3 client each read the IO, and a non-File rack
  # input can leave the upload truncated or empty. We always buffer into a
  # binmode Tempfile and attach with identify: false (content type already
  # validated by the controller).
  class StoreArtifact < BaseService
    MAX_BYTES = 100.megabytes
    CONTENT_TYPES = {
      "screenshot" => "image/png",
      "record" => "video/mp4"
    }.freeze
    FILENAMES = {
      "screenshot" => "screenshot.png",
      "record" => "record.mp4"
    }.freeze
    PNG_MAGIC = "\x89PNG\r\n\x1a\n".b.freeze
    MP4_FTYP = "ftyp".b.freeze

    class EmptyBody < StandardError; end
    class TooLarge < StandardError; end
    class InvalidPayload < StandardError; end

    def initialize(command:, io:, content_type:)
      @command = command
      @io = io
      @content_type = content_type
    end

    def call
      tempfile = buffer_io!
      begin
        verify_payload!(tempfile)
        tempfile.rewind

        command.artifact.attach(
          io: tempfile,
          filename: FILENAMES.fetch(command.command_type),
          content_type: content_type,
          identify: false
        )
        command.broadcast_admin_screenshot_preview
        command.artifact.blob
      ensure
        tempfile.close!
      end
    end

    private

    attr_reader :command, :io, :content_type

    def buffer_io!
      source = io
      source.rewind if source.respond_to?(:rewind)

      tmp = Tempfile.new(
        [ "agent-artifact-", File.extname(FILENAMES.fetch(command.command_type)) ],
        binmode: true
      )
      copied = IO.copy_stream(source, tmp, MAX_BYTES + 1)
      if copied > MAX_BYTES
        tmp.close!
        raise TooLarge
      end
      if copied.zero?
        tmp.close!
        raise EmptyBody
      end

      tmp.rewind
      tmp
    rescue TooLarge, EmptyBody
      raise
    rescue StandardError
      tmp&.close!
      raise
    end

    def verify_payload!(tempfile)
      head = tempfile.read(16).to_s.b
      tempfile.rewind

      # Proxies / mistaken URLs sometimes yield an HTML error document with 2xx.
      raise InvalidPayload, "html_body" if head.lstrip.start_with?("<".b)

      case command.command_type
      when "screenshot"
        raise InvalidPayload, "not_png" unless head.start_with?(PNG_MAGIC)
      when "record"
        raise InvalidPayload, "not_mp4" unless head.bytesize >= 8 && head.byteslice(4, 4) == MP4_FTYP
      end
    end
  end
end
