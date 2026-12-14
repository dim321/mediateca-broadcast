# frozen_string_literal: true

require "rails_helper"

RSpec.describe MediaAssets::References do
  def network_asset(organization)
    create(:media_asset, :ready, :content_validated, :with_png_file,
      organization: organization, content_type: "service", visibility: "network")
  end

  it "reports rotations, theme folders, orders, and playlists without duplicating claimed rotations" do
    organization = create(:organization, :operator)
    asset = network_asset(organization)
    rotation = create(:rotation, organization: organization, name: "Утренняя")
    create(:rotation_item, rotation: rotation, media_asset: asset)
    theme = create(:service_theme, organization: organization, name: "Салон")
    create(:rotation_item, rotation: theme.welcome_rotation, media_asset: asset)
    order = create(:advertising_order, organization: organization, media_asset: asset, product_name: "Витрина")
    create(:rotation_item, rotation: order.rotation, media_asset: asset)
    playlist = create(:playlist)
    create(:playlist_item, playlist: playlist, media_asset: asset, position: 1)
    log = create(:play_log, media_asset: asset, organization: organization)

    result = described_class.call(media_asset: asset)
    listed = result.entries.map { |entry| [ entry.kind, entry.record, entry.role ] }

    expect(listed).to include(
      [ :rotation, rotation, nil ],
      [ :service_theme, theme, :welcome ],
      [ :advertising_order, order, nil ],
      [ :playlist, playlist, nil ]
    )
    expect(listed.map { |_, record, _| record }).not_to include(order.rotation, theme.welcome_rotation)
    expect(result.play_logs).to contain_exactly(log)
    expect(result.play_log_total).to eq(1)
  end

  it "lists an order that only points at the asset through its rotation" do
    order = create(:advertising_order)
    asset = create(:media_asset, :ready, :content_validated, :with_png_file, organization: order.organization)
    create(:rotation_item, rotation: order.rotation, media_asset: asset)

    result = described_class.call(media_asset: asset)

    expect(result.entries.map(&:record)).to contain_exactly(order)
  end

  it "previews the newest play logs and reports the total" do
    asset = create(:media_asset, :ready, :with_png_file)
    screen = create(:screen)
    create_list(:play_log, 26, media_asset: asset, organization: asset.organization, screen: screen)

    result = described_class.call(media_asset: asset)

    expect(result.play_log_total).to eq(26)
    expect(result.play_logs.size).to eq(described_class::PLAY_LOG_PREVIEW_LIMIT)
    expect(result.play_logs.map(&:id)).to eq(result.play_logs.map(&:id).sort.reverse)
  end

  it "is empty when nothing points at the asset" do
    asset = create(:media_asset, :ready, :with_png_file)

    result = described_class.call(media_asset: asset)

    expect(result.entries).to be_empty
    expect(result.play_logs).to be_empty
    expect(result.play_log_total).to eq(0)
  end
end
