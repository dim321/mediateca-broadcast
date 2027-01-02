# frozen_string_literal: true

module Agent
  # Hub-wide queue: one station at a time receives its nightly commands.
  class NightSync
    LOCK_NAMESPACE = 874_204
    LOCK_KEY = 0
    TIMEOUT = 15.minutes
    NIGHT_TYPES = %w[flush_play_events sync_package].freeze

    class << self
      def enqueue_closed_stations!(now: Time.current)
        Location.find_each do |location|
          next unless location.operating_hours_configured?
          next unless Location::OperatingHours.night_started?(location.operating_hours, now, location.time_zone)

          local_date = now.in_time_zone(location.time_zone).to_date
          location.stations.find_each do |station|
            StationNightSync.find_or_create_by!(station: station, local_date: local_date)
          end
        end
      end

      def tick!(now: Time.current)
        StationNightSync.transaction do
          acquire_lock!
          current = StationNightSync.in_flight.lock.first
          current.done! if current && ready?(current, now)
          start_next!(now) unless StationNightSync.in_flight.exists?
        end
      end

      private

      # Row locks alone cannot stop two ticks from both seeing no in-flight row.
      def acquire_lock!
        ApplicationRecord.connection.execute(
          ApplicationRecord.sanitize_sql_array(
            [ "SELECT pg_advisory_xact_lock(?, ?)", LOCK_NAMESPACE, LOCK_KEY ]
          )
        )
      end

      # A timed-out station keeps its pending commands and picks them up when it returns.
      def ready?(night_sync, now)
        night_sync.issued_at <= now - TIMEOUT ||
          night_sync.station.agent_commands.pending.where(command_type: NIGHT_TYPES).none?
      end

      def start_next!(now)
        night_sync = StationNightSync.queued.order(:id).lock.first
        return unless night_sync

        NIGHT_TYPES.each { |type| Commands::EnqueueStation.call(station: night_sync.station, type: type) }
        night_sync.update!(status: "in_flight", issued_at: now)
      end
    end
  end
end
