# frozen_string_literal: true

require "rails_helper"

RSpec.describe Media::EnqueueMissingBroadcastProbesJob, type: :job do
  include ActiveJob::TestHelper

  let(:organization) { create(:organization) }
  let(:user) { create(:user, organization: organization) }

  before { ActiveJob::Base.queue_adapter = :test }

  it "enqueues probe jobs only for videos missing usable broadcast_file metadata" do
    missing = create(:media_asset, :with_mp4_file, :ready, organization: organization, uploaded_by: user, metadata: {})
    missing.broadcast_file.attach(
      io: File.open(Rails.root.join("spec/fixtures/files/broadcast.ts")),
      filename: "missing.ts",
      content_type: "video/mp2t"
    )

    present = create(:media_asset, :with_mp4_file, :ready, organization: organization, uploaded_by: user,
      duration_ms: 10_040,
      metadata: { "broadcast_file" => { "width" => 1080, "height" => 1920 } })
    present.broadcast_file.attach(
      io: File.open(Rails.root.join("spec/fixtures/files/broadcast.ts")),
      filename: "present.ts",
      content_type: "video/mp2t"
    )

    clear_enqueued_jobs

    expect {
      described_class.perform_now
    }.to have_enqueued_job(Media::BroadcastFileProbeJob).with(missing.id)

    expect(Media::BroadcastFileProbeJob).not_to have_been_enqueued.with(present.id)
  end

  it "selects geometry-complete video with missing duration_ms and skips measured video" do
    missing_duration = create(:media_asset, :with_mp4_file, :ready, organization: organization, uploaded_by: user,
      metadata: { "broadcast_file" => { "width" => 1080, "height" => 1920 } })
    missing_duration.broadcast_file.attach(
      io: File.open(Rails.root.join("spec/fixtures/files/broadcast.ts")),
      filename: "missing-duration.ts",
      content_type: "video/mp2t"
    )
    measured = create(:media_asset, :with_mp4_file, :ready, organization: organization, uploaded_by: user,
      duration_ms: 10_040,
      metadata: { "broadcast_file" => { "width" => 1080, "height" => 1920 } })
    measured.broadcast_file.attach(
      io: File.open(Rails.root.join("spec/fixtures/files/broadcast.ts")),
      filename: "measured.ts",
      content_type: "video/mp2t"
    )

    clear_enqueued_jobs
    described_class.perform_now

    expect(Media::BroadcastFileProbeJob).to have_been_enqueued.with(missing_duration.id)
    expect(Media::BroadcastFileProbeJob).not_to have_been_enqueued.with(measured.id)
  end

  it "selects ready audio with a delivery file and missing duration_ms" do
    missing_audio = create(:media_asset, :with_mp3_file, :ready, organization: organization, uploaded_by: user)
    measured_audio = create(:media_asset, :with_mp3_file, :ready, organization: organization, uploaded_by: user,
      duration_ms: 10_040)

    clear_enqueued_jobs
    described_class.perform_now

    expect(Media::BroadcastFileProbeJob).to have_been_enqueued.with(missing_audio.id)
    expect(Media::BroadcastFileProbeJob).not_to have_been_enqueued.with(measured_audio.id)
  end
end
