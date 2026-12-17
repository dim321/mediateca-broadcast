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
end
