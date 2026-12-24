# frozen_string_literal: true

require "rails_helper"

RSpec.describe Media::BroadcastFileProbeJob, type: :job do
  include ActiveJob::TestHelper

  let(:organization) { create(:organization) }
  let(:user) { create(:user, organization: organization) }

  before { ActiveJob::Base.queue_adapter = :test }

  it "persists probe metadata for an attached broadcast_file" do
    asset = create(:media_asset, :with_mp4_file, :with_broadcast_ts, :ready,
      organization: organization, uploaded_by: user, metadata: {})
    allow(Media::BroadcastFileProbe).to receive(:needed?).and_return(true)
    allow(Media::BroadcastFileProbe).to receive(:call)

    described_class.perform_now(asset.id)

    expect(Media::BroadcastFileProbe).to have_received(:call)
  end

  it "skips when usable probe is already present" do
    asset = create(:media_asset, :with_mp4_file, :with_broadcast_ts, :ready,
      organization: organization, uploaded_by: user,
      duration_ms: 10_040,
      metadata: { "broadcast_file" => { "width" => 1, "height" => 2 } })
    allow(Media::BroadcastFileProbe).to receive(:call)

    described_class.perform_now(asset.id)

    expect(Media::BroadcastFileProbe).not_to have_received(:call)
  end

  it "writes duration_ms for a geometry-complete video instead of returning on needed?" do
    asset = create(:media_asset, :with_mp4_file, :with_broadcast_ts, :ready,
      organization: organization, uploaded_by: user, duration_seconds: 10,
      metadata: { "broadcast_file" => { "width" => 1080, "height" => 1920 } })
    allow(Media::BroadcastFileProbe).to receive(:needed?).and_call_original
    allow(Media::BroadcastFileProbe).to receive(:call) do |media_asset|
      media_asset.update!(duration_ms: 10_040)
    end

    described_class.perform_now(asset.id)

    expect(Media::BroadcastFileProbe).to have_received(:call)
    expect(asset.reload.duration_ms).to eq(10_040)
  end
end
