# frozen_string_literal: true

module Api
  module Agent
    class UploadsController < ActionController::API
      def update
        command = AgentCommand.find_by!(public_id: ::Agent::ArtifactToken.verify!(params[:token]))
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
    end
  end
end
