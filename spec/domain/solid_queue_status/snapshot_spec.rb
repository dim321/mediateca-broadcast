# frozen_string_literal: true

require "rails_helper"

RSpec.describe SolidQueueStatus::Snapshot do
  def create_job!(class_name: "MediaTranscodeJob", queue_name: "default")
    SolidQueue::Job.create!(
      queue_name: queue_name,
      class_name: class_name,
      arguments: {},
      priority: 0,
      active_job_id: SecureRandom.uuid,
      scheduled_at: Time.current
    )
  end

  it "counts ready, claimed, failed, scheduled, blocked, and processes" do
    ready = create_job!(class_name: "ReadyJob")
    SolidQueue::ReadyExecution.create!(job: ready, queue_name: "default", priority: 0)

    claimed = create_job!(class_name: "ClaimedJob")
    process = SolidQueue::Process.create!(
      kind: "Worker",
      name: "worker-1",
      pid: 42,
      hostname: "job",
      last_heartbeat_at: Time.current
    )
    SolidQueue::ClaimedExecution.create!(job: claimed, process: process)

    failed = create_job!(class_name: "FailedJob")
    SolidQueue::FailedExecution.create!(
      job: failed,
      error: { exception_class: "RuntimeError", message: "boom", backtrace: [] }
    )

    scheduled = create_job!(class_name: "ScheduledJob")
    SolidQueue::ScheduledExecution.create!(
      job: scheduled,
      queue_name: "default",
      priority: 0,
      scheduled_at: 1.hour.from_now
    )

    blocked = create_job!(class_name: "BlockedJob")
    # Bypass before_create expires_at callback that needs a live ActiveJob class.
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

    snapshot = described_class.call

    expect(snapshot.available).to be(true)
    expect(snapshot.counts).to have_attributes(
      pending: 1,
      claimed: 1,
      failed: 1,
      scheduled: 1,
      blocked: 1,
      processes: 1
    )
  end

  it "lists recent failed executions with job class names" do
    job = create_job!(class_name: "ProcessMediaMetadataJob")
    SolidQueue::FailedExecution.create!(
      job: job,
      error: { exception_class: "StandardError", message: "nope", backtrace: [] }
    )

    snapshot = described_class.call

    expect(snapshot.failed_executions.map { |row| row.job.class_name }).to eq(
      [ "ProcessMediaMetadataJob" ]
    )
  end
end
