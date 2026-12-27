# frozen_string_literal: true

module Api
  module Agent
    module V1
      class BaseController < ActionController::API
        # Agent JSON is unrooted (reported_at/station/screens, events, …).
        # Default ParamsWrapper would nest under :telemetry / :play_event and
        # trip "Unpermitted parameter" on top-level permit.
        wrap_parameters false

        around_action :log_agent_request
        before_action :authenticate_station!

        rescue_from ActiveRecord::RecordNotFound do
          render json: { error: "not_found" }, status: :not_found
        end

        rescue_from ActiveRecord::RecordInvalid do |error|
          render json: { error: "invalid_record", details: error.record.errors.full_messages }, status: :unprocessable_content
        end

        private

        def log_agent_request
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          error_status = nil
          yield
        rescue StandardError => error
          # rescue_from renders after this around_action unwinds, so response.status
          # is still the default 200 while the exception is in flight.
          error_status = ActionDispatch::ExceptionWrapper.status_code_for_exception(error.class.name)
          raise
        ensure
          duration_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
          station_id = current_station&.id
          if current_station && request.path == "/api/agent/v1/commands"
            current_station.update_columns(last_command_poll_at: Time.current)
          end
          Rails.logger.info(
            "agent_request station_id=#{station_id} method=#{request.request_method} " \
            "path=#{request.path} status=#{error_status || response.status} duration_ms=#{duration_ms}"
          )
        end

        def authenticate_station!
          @current_station = Station.find_by_agent_token(bearer_token)
          return if @current_station

          render json: { error: "unauthorized" }, status: :unauthorized
        end

        def bearer_token
          scheme, token = request.authorization.to_s.split(" ", 2)
          token if scheme == "Bearer"
        end

        attr_reader :current_station
      end
    end
  end
end
