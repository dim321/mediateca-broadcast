# frozen_string_literal: true

require "rails_helper"

RSpec.describe SolidQueueStatus::Snapshot do
  # Job#after_create prepares execution: due → ready, future → scheduled.
  def create_due_job!(class_name:)
    SolidQueue::Job.create!(
      queue_name: "default",
      class_name: class_name,
      arguments: {},
      priority: 0,
      active_job_id: SecureRandom.uuid,
      scheduled_at: Time.current
    )
  end

  def create_process!(name:)
    SolidQueue::Process.create!(
      kind: "Worker",
      name: name,
      pid: 42,
      hostname: "job",
      last_heartbeat_at: Time.current
    )
  end

  it "counts ready jobs and registered processes" do
    create_due_job!(class_name: "ReadyJob")
    create_process!(name: "worker-ready")

    snapshot = described_class.call

    expect(snapshot.available).to be(true)
    expect(snapshot.counts).to have_attributes(pending: 1, processes: 1)
  end

  it "counts claimed and failed after leaving ready" do
    process = create_process!(name: "worker-claimed")
    claimed = create_due_job!(class_name: "ClaimedJob")
    claimed.ready_execution.destroy!
    SolidQueue::ClaimedExecution.create!(job: claimed, process: process)

    failed = create_due_job!(class_name: "FailedJob")
    failed.ready_execution.destroy!
    SolidQueue::FailedExecution.create!(
      job: failed,
      error: { exception_class: "RuntimeError", message: "boom", backtrace: [] }
    )

    expect(described_class.call.counts).to have_attributes(claimed: 1, failed: 1, pending: 0)
  end

  it "counts scheduled and blocked jobs" do
    SolidQueue::Job.create!(
      queue_name: "default",
      class_name: "ScheduledJob",
      arguments: {},
      priority: 0,
      active_job_id: SecureRandom.uuid,
      scheduled_at: 1.hour.from_now
    )

    blocked = create_due_job!(class_name: "BlockedJob")
    blocked.ready_execution.destroy!
    SolidQueue::BlockedExecution.insert_all!([
      {
        job_id: blocked.id,
        queue_name: "default",
        priority: 0,
        concurrency_key: "encode:1",
        expires_at: 1.hour.from_now,
        created_at: Time.current
      }
    ])

    expect(described_class.call.counts).to have_attributes(scheduled: 1, blocked: 1)
  end

  it "lists recent failed executions with job class names" do
    job = create_due_job!(class_name: "ProcessMediaMetadataJob")
    job.ready_execution.destroy!
    SolidQueue::FailedExecution.create!(
      job: job,
      error: { exception_class: "StandardError", message: "nope", backtrace: [] }
    )

    expect(described_class.call.failed_executions.map { |row| row.job.class_name }).to eq(
      [ "ProcessMediaMetadataJob" ]
    )
  end
end
