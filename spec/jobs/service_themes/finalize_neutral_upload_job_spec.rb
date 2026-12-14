# frozen_string_literal: true

require "rails_helper"

RSpec.describe ServiceThemes::FinalizeNeutralUploadJob do
  include ActiveJob::TestHelper

  let(:operator) { create(:organization, :operator) }
  let(:user) { create(:user, :manager, organization: operator) }
  let(:theme) { ServiceThemes::Create.call(organization: operator, name: "Салон красоты") }

  def asset_with_intent(attrs = {})
    create(:media_asset, :ready, :with_mp4_file, :with_broadcast_ts,
      organization: operator,
      content_type: "neutral",
      visibility: "network",
      uploaded_by: user,
      metadata: {
        ServiceThemes::FinalizeNeutralUpload::INTENT_KEY => { "theme_id" => theme.id, "role" => "neutral" }
      },
      **attrs)
  end

  before do
    ActiveJob::Base.queue_adapter = :test
    allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_remove_to)
  end

  it "verifies and places a ready neutral upload" do
    asset = asset_with_intent

    expect {
      described_class.perform_now(asset.id)
    }.to change(RotationItem, :count).by(1)

    asset.reload
    expect(asset).to be_content_validated
    expect(asset.metadata[ServiceThemes::FinalizeNeutralUpload::INTENT_KEY]).to be_nil
    expect(theme.neutral_rotation.rotation_items.find_by(media_asset: asset)).to be_present
  end

  it "retries when the asset is not broadcast-ready yet" do
    asset = create(:media_asset, :with_mp4_file,
      organization: operator,
      content_type: "neutral",
      visibility: "network",
      uploaded_by: user,
      processing_status: :ready,
      metadata: {
        ServiceThemes::FinalizeNeutralUpload::INTENT_KEY => { "theme_id" => theme.id, "role" => "neutral" }
      })
    clear_enqueued_jobs

    # retry_on swallows the exception on perform_now and re-enqueues the job
    expect {
      described_class.perform_now(asset.id)
    }.to have_enqueued_job(described_class).with(asset.id)

    asset.reload
    expect(asset.metadata[ServiceThemes::FinalizeNeutralUpload::INTENT_KEY]).to be_present
    expect(asset).not_to be_content_validated
  end

  it "retries when place fails so a later attempt can finish" do
    asset = asset_with_intent
    clear_enqueued_jobs
    allow(ServiceThemes::PlaceValidatedClip).to receive(:call)
      .and_raise(ActiveRecord::RecordNotUnique, "duplicate key")

    expect {
      described_class.perform_now(asset.id)
    }.to have_enqueued_job(described_class).with(asset.id)

    asset.reload
    expect(asset.metadata[ServiceThemes::FinalizeNeutralUpload::INTENT_KEY]).to be_present
    expect(asset).not_to be_content_validated
  end

  it "finalizes several ready uploads without leaving orphans", :concurrency do
    assets = Array.new(max_workers) { asset_with_intent }

    outcomes = map_barrier(assets) { |asset| described_class.perform_now(asset.id) }

    expect(outcomes.map(&:first)).to all(eq(:ok))
    expect(assets.map(&:reload)).to all(be_content_validated)
    expect(assets.map { |asset| asset.metadata[ServiceThemes::FinalizeNeutralUpload::INTENT_KEY] }).to all(be_nil)
    expect(theme.neutral_rotation.rotation_items.where(media_asset: assets).count).to eq(assets.size)
  end
end
