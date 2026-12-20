# frozen_string_literal: true

require "rails_helper"

RSpec.describe Playlists::ScreenDayItems do
  it "reads the stored daily playlist for one screen and does not enqueue generation" do
    station = create(:station)
    screen = create(:screen, station: station)
    other = create(:screen, station: station)
    playlist = create(:playlist, station: station, for_date: Date.new(2026, 9, 2), status: "current")
    own_item = create(:playlist_item, playlist: playlist, position: 1)
    other_item = create(:playlist_item, playlist: playlist, position: 2)
    own_item.playlist_item_screens.delete_all
    other_item.playlist_item_screens.delete_all
    create(:playlist_item_screen, playlist_item: own_item, screen: screen)
    create(:playlist_item_screen, playlist_item: other_item, screen: other)

    expect {
      result = described_class.call(screen: screen, date: Date.new(2026, 9, 2))

      expect(result.playlist).to eq(playlist)
      expect(result.items.map(&:id)).to eq([ own_item.id ])
    }.not_to have_enqueued_job(Playlists::GenerateForDateJob)
  end

  it "keeps the media list for the whole day when one file is selected" do
    station = create(:station)
    screen = create(:screen, station: station)
    playlist = create(:playlist, station: station, for_date: Date.new(2026, 9, 2), status: "current")
    first = create(:playlist_item, playlist: playlist, position: 1)
    second = create(:playlist_item, playlist: playlist, position: 2)
    first.playlist_item_screens.delete_all
    second.playlist_item_screens.delete_all
    create(:playlist_item_screen, playlist_item: first, screen: screen)
    create(:playlist_item_screen, playlist_item: second, screen: screen)

    result = described_class.call(screen: screen, date: Date.new(2026, 9, 2), media_asset_id: first.media_asset_id)

    expect(result.items.map(&:id)).to eq([ first.id ])
    expect(result.media_assets.map(&:id)).to contain_exactly(first.media_asset_id, second.media_asset_id)
  end
end
