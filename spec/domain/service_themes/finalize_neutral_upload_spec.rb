# frozen_string_literal: true

require "rails_helper"

RSpec.describe ServiceThemes::FinalizeNeutralUpload do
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
        described_class::INTENT_KEY => { "theme_id" => theme.id, "role" => "neutral" }
      },
      **attrs)
  end

  it "marks the asset verified and places it into the neutral folder" do
    asset = asset_with_intent

    expect {
      described_class.call(media_asset: asset)
    }.to change(RotationItem, :count).by(1)

    asset.reload
    expect(asset).to be_content_validated
    expect(asset.content_validated_by).to eq(user)
    expect(asset.metadata[described_class::INTENT_KEY]).to be_nil
    expect(theme.neutral_rotation.rotation_items.find_by(media_asset: asset)).to be_present
  end

  it "broadcasts the new folder row to the media library stream" do
    asset = asset_with_intent
    allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_remove_to)

    described_class.call(media_asset: asset)

    expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with(
      [ operator, :media_library ],
      hash_including(
        target: ActionView::RecordIdentifier.dom_id(theme.neutral_rotation, :clips),
        html: a_string_including("/admin/media_assets/#{asset.id}")
      )
    )
  end

  it "is a no-op without an auto-place intent" do
    asset = create(:media_asset, :ready, :with_mp4_file, :with_broadcast_ts,
      organization: operator, content_type: "neutral", visibility: "network", uploaded_by: user)

    expect {
      described_class.call(media_asset: asset)
    }.not_to change(RotationItem, :count)
  end

  it "skips when the asset is not broadcast-ready and keeps the intent" do
    asset = create(:media_asset, :with_mp4_file,
      organization: operator,
      content_type: "neutral",
      visibility: "network",
      uploaded_by: user,
      processing_status: :processing,
      metadata: {
        described_class::INTENT_KEY => { "theme_id" => theme.id, "role" => "neutral" }
      })

    expect {
      described_class.call(media_asset: asset)
    }.not_to change(RotationItem, :count)

    expect(asset.reload.metadata[described_class::INTENT_KEY]).to be_present
  end

  it "keeps the intent and re-raises when place hits a uniqueness race" do
    asset = asset_with_intent
    allow(ServiceThemes::PlaceValidatedClip).to receive(:call)
      .and_raise(ActiveRecord::RecordNotUnique, "duplicate key")

    expect {
      described_class.call(media_asset: asset)
    }.to raise_error(ActiveRecord::RecordNotUnique)

    asset.reload
    expect(asset).not_to be_content_validated
    expect(asset.metadata[described_class::INTENT_KEY]).to be_present
  end

  it "finalizes several ready uploads into the same folder without orphans", :concurrency do
    assets = Array.new(6) { asset_with_intent }
    allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_remove_to)

    ready = Queue.new
    go = Queue.new
    errors = Queue.new

    threads = assets.map do |asset|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          go.pop
          described_class.call(media_asset: asset)
        rescue StandardError => e
          errors << e
        end
      end
    end

    assets.size.times { ready.pop }
    assets.size.times { go << true }
    threads.each(&:join)

    expect(Array.new(errors.size) { errors.pop }).to be_empty
    expect(assets.map(&:reload)).to all(be_content_validated)
    expect(assets.map { |asset| asset.metadata[described_class::INTENT_KEY] }).to all(be_nil)
    expect(theme.neutral_rotation.rotation_items.where(media_asset: assets).count).to eq(6)
  end
end
