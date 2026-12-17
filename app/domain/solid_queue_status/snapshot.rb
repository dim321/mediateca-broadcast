# frozen_string_literal: true

module SolidQueueStatus
  # Read-only view of Solid Queue DB tables (pending/claimed/failed/scheduled + processes).
  # Uses SolidQueue::* models, which in production connect to the separate queue database —
  # not the web process list. Safe when jobs run in a dedicated `bin/jobs` container.
  class Snapshot < ServiceObject
    RECENT_LIMIT = 25

    Counts = Data.define(:pending, :claimed, :failed, :scheduled, :blocked, :processes)
    Result = Data.define(
      :available,
      :counts,
      :processes,
      :failed_executions,
      :ready_executions,
      :claimed_executions,
      :scheduled_executions
    )

    EMPTY_COUNTS = Counts.new(
      pending: 0,
      claimed: 0,
      failed: 0,
      scheduled: 0,
      blocked: 0,
      processes: 0
    ).freeze

    def call
      return unavailable_result unless tables_present?

      Result.new(
        available: true,
        counts: Counts.new(
          pending: SolidQueue::ReadyExecution.count,
          claimed: SolidQueue::ClaimedExecution.count,
          failed: SolidQueue::FailedExecution.count,
          scheduled: SolidQueue::ScheduledExecution.count,
          blocked: SolidQueue::BlockedExecution.count,
          processes: SolidQueue::Process.count
        ),
        processes: SolidQueue::Process.order(last_heartbeat_at: :desc).limit(RECENT_LIMIT).to_a,
        failed_executions: SolidQueue::FailedExecution.includes(:job).order(created_at: :desc).limit(RECENT_LIMIT).to_a,
        ready_executions: SolidQueue::ReadyExecution.includes(:job).order(priority: :asc, job_id: :asc).limit(RECENT_LIMIT).to_a,
        claimed_executions: SolidQueue::ClaimedExecution.includes(:job, :process).order(created_at: :desc).limit(RECENT_LIMIT).to_a,
        scheduled_executions: SolidQueue::ScheduledExecution.includes(:job).order(scheduled_at: :asc).limit(RECENT_LIMIT).to_a
      )
    end

    private

    def tables_present?
      connection = SolidQueue::Record.connection
      %w[
        solid_queue_jobs
        solid_queue_ready_executions
        solid_queue_claimed_executions
        solid_queue_failed_executions
        solid_queue_scheduled_executions
        solid_queue_blocked_executions
        solid_queue_processes
      ].all? { |table| connection.table_exists?(table) }
    end

    def unavailable_result
      Result.new(
        available: false,
        counts: EMPTY_COUNTS,
        processes: [],
        failed_executions: [],
        ready_executions: [],
        claimed_executions: [],
        scheduled_executions: []
      )
    end
  end
end
