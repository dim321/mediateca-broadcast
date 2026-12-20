# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin screen playlist", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:operator_org) { create(:organization, :operator) }
  let(:operator) { create(:user, :manager, organization: operator_org) }
  let(:location) { create(:location, time_zone: "Asia/Bangkok") }
  let(:station) { create(:station, location: location) }
  let(:screen) { create(:screen, station: station, name: "Витрина 1") }

  before { sign_in_as(operator) }

  it "shows only this screen's items for the selected day" do
    other = create(:screen, station: station, name: "Витрина 2")
    zone = Time.find_zone!("Asia/Bangkok")
    playlist = create(
      :playlist,
      station: station,
      for_date: Date.new(2026, 9, 2),
      status: "current",
      broadcast_day_starts_at: zone.local(2026, 9, 2, 0, 0, 0)
    )
    own_item = create(:playlist_item, playlist: playlist, offset_seconds: 3.hours.to_i, duration_seconds: 10, position: 1)
    other_item = create(:playlist_item, playlist: playlist, offset_seconds: 4.hours.to_i, duration_seconds: 10, position: 2)
    own_item.playlist_item_screens.delete_all
    other_item.playlist_item_screens.delete_all
    create(:playlist_item_screen, playlist_item: own_item, screen: screen)
    create(:playlist_item_screen, playlist_item: other_item, screen: other)

    get admin_screen_playlist_path(screen), params: { date: "2026-09-02" }

    rows = Nokogiri::HTML(response.body).css("[data-testid='screen-playlist-items'] tr[data-playlist-item-id]")
    expect(response).to have_http_status(:success)
    expect(rows.map { |row| row["data-playlist-item-id"] }).to eq([ own_item.id.to_s ])
    expect(response.body).not_to include(%(data-playlist-item-id="#{other_item.id}"))
    expect(response.body).to include(I18n.t("admin.screens.playlist.title", name: screen.name))
  end

  it "filters the day playlist to the chosen media file" do
    playlist = create(:playlist, station: station, for_date: Date.new(2026, 9, 2), status: "current")
    first = create(:playlist_item, playlist: playlist, position: 1)
    second = create(:playlist_item, playlist: playlist, position: 2)
    first.playlist_item_screens.delete_all
    second.playlist_item_screens.delete_all
    create(:playlist_item_screen, playlist_item: first, screen: screen)
    create(:playlist_item_screen, playlist_item: second, screen: screen)

    get admin_screen_playlist_path(screen), params: { date: "2026-09-02", media_asset_id: first.media_asset_id }

    document = Nokogiri::HTML(response.body)
    rows = document.css("[data-testid='screen-playlist-items'] tr[data-playlist-item-id]")
    expect(rows.map { |row| row["data-playlist-item-id"] }).to eq([ first.id.to_s ])
    expect(document.at_css("option[value='#{second.media_asset_id}']")).to be_present
    expect(document.at_css("select[name='media_asset_id'] option[selected][value='#{first.media_asset_id}']")).to be_present
  end

  it "defaults the date to today in the application time zone" do
    travel_to(Time.utc(2026, 12, 20, 10, 0, 0)) do
      get admin_screen_playlist_path(screen)
    end

    document = Nokogiri::HTML(response.body)
    expect(document.at_css("input[name='date']")["value"]).to eq("2026-12-20")
    expect(response.body).to include(I18n.t("admin.stations.closed_day"))
  end

  it "hides the admin chrome when printing" do
    get admin_screen_playlist_path(screen)

    document = Nokogiri::HTML(response.body)
    expect(document.at_css("nav").parent["class"]).to include("print:hidden")
    expect(document.at_css("aside").parent["class"]).to include("print:hidden")
    expect(document.at_css("form[data-testid='screen-playlist-filters']")["class"]).to include("print:hidden")
    expect(document.at_css("main")["class"]).to include("print:ml-0")
  end
end
