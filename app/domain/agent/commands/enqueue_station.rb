# frozen_string_literal: true

module Agent
  module Commands
    class EnqueueStation < BaseService
      def initialize(station:, type:)
        @station = station
        @type = type.to_s
      end

      def call
        raise ArgumentError, "unknown_station_type" unless AgentCommand::STATION_TYPES.include?(type)

        existing = pending
        return existing if existing

        create_command
      rescue ActiveRecord::RecordNotUnique
        pending!
      end

      private

      attr_reader :station, :type

      def pending
        station.agent_commands.pending.find_by(command_type: type)
      end

      def pending!
        station.agent_commands.pending.find_by!(command_type: type)
      end

      def create_command
        command = AgentCommand.transaction(requires_new: true) do
          station.agent_commands.create!(
            screen: nil,
            public_id: "cmd_#{SecureRandom.uuid}",
            command_type: type,
            params: {},
            issued_at: Time.current,
            status: "pending"
          )
        end
        Rails.logger.info(
          "agent_command_issued station_id=#{station.id} command_id=#{command.public_id} " \
          "command_type=#{command.command_type} issued_at=#{command.issued_at.utc.iso8601}"
        )
        command
      end
    end
  end
end
