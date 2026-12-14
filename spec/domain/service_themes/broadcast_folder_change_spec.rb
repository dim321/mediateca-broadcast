# frozen_string_literal: true

require "rails_helper"

RSpec.describe ServiceThemes::BroadcastFolderChange do
  let(:operator) { create(:organization, :operator) }
  let(:user) { create(:user, :manager, organization: operator) }
  let(:theme) { ServiceThemes::Create.call(organization: operator, name: "Салон красоты") }
  let(:asset) do
    create(:media_asset, :ready, :with_mp4_file, :content_validated,
      organization: operator, content_type: "neutral", visibility: "network", uploaded_by: user)
  end

  before do
    allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_remove_to)
  end

  it "replaces an empty folder list when the first clip arrives" do
    item = theme.neutral_rotation.rotation_items.create!(media_asset: asset)

    described_class.call(
      theme: theme,
      rotation: theme.neutral_rotation,
      added_item: item,
      notice: I18n.t("admin.service_themes.clip_placed")
    )

    expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with(
      [ operator, :media_library ],
      hash_including(
        target: ActionView::RecordIdentifier.dom_id(theme.neutral_rotation, :clips),
        html: a_string_including("/admin/media_assets/#{asset.id}")
      )
    )
    expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with(
      [ operator, :media_library ],
      hash_including(
        target: "flash",
        html: a_string_including(I18n.t("admin.service_themes.clip_placed"))
      )
    )
  end

  it "replaces the whole folder list when another clip arrives" do
    first = create(:media_asset, :ready, :with_mp4_file, :content_validated,
      organization: operator, content_type: "neutral", visibility: "network", uploaded_by: user)
    theme.neutral_rotation.rotation_items.create!(media_asset: first)
    item = theme.neutral_rotation.rotation_items.create!(media_asset: asset)

    described_class.call(
      theme: theme,
      rotation: theme.neutral_rotation,
      added_item: item,
      notice: I18n.t("admin.service_themes.clip_placed")
    )

    expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with(
      [ operator, :media_library ],
      hash_including(
        target: ActionView::RecordIdentifier.dom_id(theme.neutral_rotation, :clips),
        html: a_string_including("/admin/media_assets/#{asset.id}")
          .and(a_string_including("/admin/media_assets/#{first.id}"))
      )
    )
    expect(Turbo::StreamsChannel).not_to have_received(:broadcast_append_to)
  end
end

