# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin station playlist", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:operator_org) { create(:organization, :operator) }
  let(:operator) { create(:user, :manager, organization: operator_org) }
  let(:location) { create(:location, time_zone: "Asia/Bangkok") }
  let(:station) { create(:station, location: location) }

  before { sign_in_as(operator) }

  it "renders starts_at without offset, source, or media plan columns" do
    zone = Time.find_zone!("Asia/Bangkok")
    now = zone.local(2026, 9, 2, 12, 0, 0)
    anchor = zone.local(2026, 9, 2, 0, 0, 0)
    playlist = create(
      :playlist,
      station: station,
      for_date: Date.new(2026, 9, 2),
      status: "current",
      broadcast_day_starts_at: anchor
    )
    create(:playlist_item, playlist: playlist, offset_seconds: 12.hours.to_i, source_kind: "filler", position: 1)

    travel_to(now) do
      get admin_station_playlist_path(station), params: { date: "2026-09-02" }
    end

    expect(response).to have_http_status(:success)
    expect(response.body).to include((anchor + 12.hours).in_time_zone("Asia/Bangkok").iso8601)
    expect(response.body).to include(I18n.t("activerecord.attributes.playlist_item.starts_at"))
    expect(response.body).not_to include(I18n.t("activerecord.attributes.playlist_item.offset_seconds"))
    expect(response.body).not_to include(I18n.t("activerecord.attributes.playlist_item.source_kind"))
    expect(response.body).not_to include(I18n.t("activerecord.attributes.playlist_item.media_plan"))
  end

  it "shows only items overlapping now ±1 minute" do
    zone = Time.find_zone!("Asia/Bangkok")
    now = zone.local(2026, 9, 2, 12, 0, 0)
    anchor = zone.local(2026, 9, 2, 0, 0, 0)
    playlist = create(
      :playlist,
      station: station,
      for_date: Date.new(2026, 9, 2),
      status: "current",
      broadcast_day_starts_at: anchor
    )
    near = create(:playlist_item, playlist: playlist, offset_seconds: 12.hours.to_i, duration_seconds: 10, position: 1)
    far = create(:playlist_item, playlist: playlist, offset_seconds: 12.hours.to_i - 2.minutes.to_i, duration_seconds: 10, position: 2)

    travel_to(now) do
      get admin_station_playlist_path(station), params: { date: "2026-09-02" }
    end

    document = Nokogiri::HTML(response.body)
    rows = document.css("[data-testid='station-playlist-items'] tr[data-playlist-item-id]")
    expect(rows.map { |row| row["data-playlist-item-id"] }).to eq([ near.id.to_s ])
    expect(response.body).not_to include(%(data-playlist-item-id="#{far.id}"))
  end

  it "includes an item that overlaps the start of the ±1 minute window" do
    zone = Time.find_zone!("Asia/Bangkok")
    now = zone.local(2026, 9, 2, 12, 0, 0)
    anchor = zone.local(2026, 9, 2, 0, 0, 0)
    playlist = create(
      :playlist,
      station: station,
      for_date: Date.new(2026, 9, 2),
      status: "current",
      broadcast_day_starts_at: anchor
    )
    overlapping = create(
      :playlist_item,
      playlist: playlist,
      offset_seconds: 12.hours.to_i - 1.minute.to_i - 5,
      duration_seconds: 10,
      position: 1
    )

    travel_to(now) do
      get admin_station_playlist_path(station), params: { date: "2026-09-02" }
    end

    rows = Nokogiri::HTML(response.body).css("[data-testid='station-playlist-items'] tr[data-playlist-item-id]")
    expect(rows.map { |row| row["data-playlist-item-id"] }).to eq([ overlapping.id.to_s ])
  end

  it "shows the near-now empty state when the playlist has items outside the window" do
    zone = Time.find_zone!("Asia/Bangkok")
    now = zone.local(2026, 9, 2, 12, 0, 0)
    playlist = create(
      :playlist,
      station: station,
      for_date: Date.new(2026, 9, 2),
      status: "current",
      broadcast_day_starts_at: zone.local(2026, 9, 2, 0, 0, 0)
    )
    create(:playlist_item, playlist: playlist, offset_seconds: 3.hours.to_i, duration_seconds: 10, position: 1)

    travel_to(now) do
      get admin_station_playlist_path(station), params: { date: "2026-09-02" }
    end

    expect(response.body).to include(I18n.t("admin.stations.playlist_near_now_empty"))
    expect(response.body).not_to include("data-testid=\"station-playlist-items\"")
  end
end
