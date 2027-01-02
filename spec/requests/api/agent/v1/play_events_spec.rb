# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Api::Agent::V1::PlayEvents', type: :request do
  describe 'POST /api/agent/v1/play_events' do
    it 'records a start event as a play log for package media' do
      client = create(:organization, :client)
      station = create(:station)
      token = station.assign_agent_token!
      screen = create(:screen, station:)
      media_asset = create_packaged_media(client:, screen:)
      started_at = Time.utc(2026, 8, 3, 3, 0, 0)

      expect do
        post_play_event(screen:, media_asset:, started_at:, token:)
      end.to change(PlayLog, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include('play_log_ids' => [ PlayLog.last.id ])
      expect(PlayLog.last).to have_attributes(
        organization: client, screen:, media_asset:, started_at:, source: 'agent'
      )
    end

    it 'rejects events for a screen on another station' do
      station = create(:station)
      token = station.assign_agent_token!
      other_screen = create(:screen)
      media_asset = create(:media_asset, :ready, :with_png_file, organization: create(:organization, :client))

      expect do
        post_play_event(screen: other_screen, media_asset:, started_at: Time.current, token:)
      end.not_to change(PlayLog, :count)

      expect(response).to have_http_status(:not_found)
    end

    it 'rejects media assets that are not in the station package' do
      client = create(:organization, :client)
      station = create(:station)
      token = station.assign_agent_token!
      screen = create(:screen, station:)
      media_asset = create(:media_asset, :ready, :with_png_file, organization: client)

      expect do
        post_play_event(screen:, media_asset:, started_at: Time.current, token:)
      end.not_to change(PlayLog, :count)

      expect(response).to have_http_status(:not_found)
    end

    it 'records filler from a current playlist against the operator organization (AE12)' do
      operator = create(:organization, :operator)
      station = create(:station)
      token = station.assign_agent_token!
      screen = create(:screen, station:)
      media_asset = create(:media_asset, :ready, :with_png_file, organization: operator)
      playlist = create(:playlist, station:, for_date: Date.current, generated_at: Time.current)
      create(:playlist_item, playlist:, media_asset:, source_kind: 'filler', position: 1).tap do |item|
        item.screens = [ screen ]
        item.save!
      end
      started_at = Time.utc(2026, 9, 2, 9, 0, 0)

      expect do
        post_play_event(screen:, media_asset:, started_at:, token:)
      end.to change(PlayLog, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(PlayLog.last).to have_attributes(
        organization: operator, screen:, media_asset:, started_at:, source: 'agent'
      )
    end

    it 'rejects an asset that is not on the current playlist for that screen (AE12)' do
      create(:organization, :operator)
      station = create(:station)
      token = station.assign_agent_token!
      screen = create(:screen, station:)
      listed = create(:media_asset, :ready, :with_png_file)
      other = create(:media_asset, :ready, :with_png_file)
      playlist = create(:playlist, station:, for_date: Date.current, generated_at: Time.current)
      create(:playlist_item, playlist:, media_asset: listed, source_kind: 'filler', position: 1).tap do |item|
        item.screens = [ screen ]
        item.save!
      end

      expect do
        post_play_event(screen:, media_asset: other, started_at: Time.current, token:)
      end.not_to change(PlayLog, :count)

      expect(response).to have_http_status(:not_found)
    end

    it "accepts a night flush for a superseded item generated more than 2 hours ago" do
      operator = create(:organization, :operator)
      station = create(:station)
      token = station.assign_agent_token!
      screen = create(:screen, station:)
      listed = create(:media_asset, :ready, :with_png_file, organization: operator)
      aired = create(:media_asset, :ready, :with_png_file, organization: operator)
      current = create(:playlist, station:, for_date: Date.current, generated_at: Time.current)
      create(:playlist_item, playlist: current, media_asset: listed, source_kind: "filler", position: 1).tap do |item|
        item.screens = [ screen ]
        item.save!
      end
      superseded = create(
        :playlist,
        station:,
        for_date: Date.current,
        generated_at: 12.hours.ago,
        status: "superseded",
        version: 1
      )
      create(:playlist_item, playlist: superseded, media_asset: aired, source_kind: "filler", position: 1).tap do |item|
        item.screens = [ screen ]
        item.save!
      end
      started_at = 10.hours.ago

      expect do
        post_play_event(screen:, media_asset: aired, started_at:, token:)
      end.to change(PlayLog, :count).by(1)

      expect(response).to have_http_status(:created)
    end

    it 'returns 401 without an agent token' do
      post '/api/agent/v1/play_events', params: { events: [] }, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  private

  def create_packaged_media(client:, screen:)
    media_asset = create(:media_asset, :ready, :content_validated, :with_png_file, organization: client)
    rotation = create(:rotation, organization: client)
    create(:rotation_item, rotation:, media_asset:, position: 1)
    group = create(:broadcast_point_group, organization: client)
    create(:broadcast_point_group_membership, broadcast_point_group: group, screen:)
    create(
      :media_plan,
      organization: client,
      rotation:,
      broadcast_point_group: group,
      starts_at: 1.hour.ago,
      ends_at: 2.hours.from_now
    )
    media_asset
  end

  def post_play_event(screen:, media_asset:, started_at:, token:)
    post '/api/agent/v1/play_events',
      params: {
        events: [ {
          screen_id: screen.id,
          media_asset_id: media_asset.id,
          started_at: started_at.iso8601
        } ]
      },
      headers: agent_authorization_headers(token),
      as: :json
  end
end
