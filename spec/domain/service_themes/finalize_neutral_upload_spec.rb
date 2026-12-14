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
end
