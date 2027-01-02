# frozen_string_literal: true

module Api
  module Agent
    class UploadsController < ActionController::API
      around_action :log_agent_request

      def update
        command = AgentCommand.find_by!(public_id: ::Agent::ArtifactToken.verify!(params[:token]))
        @agent_request_station_id = command.station_id
        return head :unprocessable_content unless command.expects_upload?

        expected = ::Agent::StoreArtifact::CONTENT_TYPES.fetch(command.command_type)
        return head :unsupported_media_type unless request.media_type == expected

        # Prefer the CONTENT_LENGTH header (nil when absent). Do not use
        # request.content_length — ActionDispatch maps a missing header to 0 via
        # `super.to_i`, which falsely rejects chunked/unknown-length bodies.
        declared = request.headers["Content-Length"].presence&.to_i
        return render json: { error: "empty_body" }, status: :unprocessable_content if declared == 0
        return head :content_too_large if declared && declared > ::Agent::StoreArtifact::MAX_BYTES

        ::Agent::StoreArtifact.call(command:, io: request.body, content_type: expected)
        head :no_content
      rescue ::Agent::StoreArtifact::EmptyBody
        render json: { error: "empty_body" }, status: :unprocessable_content
      rescue ::Agent::StoreArtifact::TooLarge
        head :content_too_large
      rescue ::Agent::StoreArtifact::InvalidPayload
        render json: { error: "invalid_payload" }, status: :unprocessable_content
      rescue ActiveSupport::MessageVerifier::InvalidSignature, ActiveRecord::RecordNotFound
        head :forbidden
      end

      private

      def log_agent_request
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        error_status = nil
        yield
      rescue StandardError => error
        # Action-level rescues already set the response. Unhandled errors still
        # have the default 200 here; log the status Rails will return, then re-raise.
        error_status = ActionDispatch::ExceptionWrapper.status_code_for_exception(error.class.name)
        raise
      ensure
        duration_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
        Rails.logger.info(
          "agent_request station_id=#{@agent_request_station_id} method=#{request.request_method} " \
          "path=#{request.path} status=#{error_status || response.status} duration_ms=#{duration_ms}"
        )
      end
    end
  end
end
