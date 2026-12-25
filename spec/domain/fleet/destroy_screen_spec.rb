# frozen_string_literal: true

require "rails_helper"

RSpec.describe Fleet::DestroyScreen do
  let(:station) { create(:station) }
  let(:screen) { create(:screen, station: station, network_registered: false) }

  it "deletes an unregistered screen with playlist links, play logs, and group membership" do
    playlist = create(:playlist, station: station, fingerprint: "ready")
    item = create(:playlist_item, playlist: playlist)
    item.playlist_item_screens.delete_all
    create(:playlist_item_screen, playlist_item: item, screen: screen)
    create(:play_log, screen: screen)
    create(:broadcast_point_group_membership, screen: screen)

    expect {
      described_class.call(screen: screen)
    }.to change(Screen, :count).by(-1)

    expect(PlaylistItemScreen.where(screen_id: screen.id)).to be_empty
    expect(PlayLog.where(screen_id: screen.id)).to be_empty
    expect(BroadcastPointGroupMembership.where(screen_id: screen.id)).to be_empty
    expect(playlist.reload.fingerprint).to be_nil
  end

  it "deletes an unregistered screen that only has a draft order line" do
    order = create(:advertising_order, :draft)
    line = create(:advertising_order_line, advertising_order: order, screen: screen)

    described_class.call(screen: screen)

    expect(Screen.where(id: screen.id)).to be_empty
    expect(AdvertisingOrderLine.where(id: line.id)).to be_empty
    expect(order.reload).to be_draft
  end

  it "rejects a network-registered screen" do
    screen.update!(network_registered: true)

    expect {
      described_class.call(screen: screen)
    }.to raise_error(Fleet::DestroyScreen::NetworkRegistered)

    expect(screen.reload).to be_persisted
  end

  it "rejects a screen with an active advertising order" do
    order = create(:advertising_order, status: :active)
    create(:advertising_order_line, advertising_order: order, screen: screen)

    expect {
      described_class.call(screen: screen)
    }.to raise_error(Fleet::DestroyScreen::ActiveOrderPresent)

    expect(screen.reload).to be_persisted
  end

  it "soft-cancels a sole-screen active media plan before destroy" do
    plan = create(:media_plan, status: :active)
    plan.media_plan_screens.delete_all
    create(:media_plan_screen, media_plan: plan, screen: screen)

    described_class.call(screen: screen)

    expect(Screen.where(id: screen.id)).to be_empty
    expect(plan.reload).to be_cancelled
    expect(plan.airtime_booking.reload).to be_cancelled
  end

  it "rejects destroying the sole audio pseudo-screen" do
    audio_station = create(:station, :audio)
    audio_screen = audio_station.screens.sole
    audio_screen.update!(network_registered: false)

    expect {
      described_class.call(screen: audio_screen)
    }.to raise_error(ActiveRecord::RecordNotDestroyed)

    expect(audio_screen.reload).to be_persisted
  end
end
