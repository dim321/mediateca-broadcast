# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: media_assets
#
#  id                      :bigint           not null, primary key
#  content_kind            :string           not null
#  content_type            :string           not null
#  content_validated_at    :datetime
#  duration_ms             :integer
#  duration_seconds        :integer
#  metadata                :jsonb            not null
#  orientation             :string           default("portrait"), not null
#  processing_status       :string           default("pending"), not null
#  strip_audio             :boolean          default(TRUE), not null
#  visibility              :string           not null
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  content_validated_by_id :bigint
#  organization_id         :bigint           not null
#  uploaded_by_id          :bigint
#
# Indexes
#
#  index_media_assets_on_content_type                           (content_type)
#  index_media_assets_on_content_validated_by_id                (content_validated_by_id)
#  index_media_assets_on_organization_id                        (organization_id)
#  index_media_assets_on_organization_id_and_created_at         (organization_id,created_at DESC)
#  index_media_assets_on_organization_id_and_processing_status  (organization_id,processing_status)
#  index_media_assets_on_uploaded_by_id                         (uploaded_by_id)
#  index_media_assets_on_visibility                             (visibility)
#
# Foreign Keys
#
#  fk_rails_...  (content_validated_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (organization_id => organizations.id)
#  fk_rails_...  (uploaded_by_id => users.id) ON DELETE => nullify
#
RSpec.describe MediaAsset, type: :model do
  include ActiveJob::TestHelper

  before { ActiveJob::Base.queue_adapter = :test }

  describe "validations" do
    it "requires a file on create" do
      asset = build(:media_asset)
      expect(asset).not_to be_valid
      expect(asset.errors[:file]).to be_present
    end

    it "rejects unsupported content types" do
      org = create(:organization)
      uploader = create(:user, organization: org)
      asset = build(:media_asset, organization: org, uploaded_by: uploader)
      asset.file.attach(
        io: StringIO.new("x"),
        filename: "bad.exe",
        content_type: "application/octet-stream"
      )
      expect(asset).not_to be_valid
      expect(asset.errors[:file]).to be_present
    end

    it "accepts mpeg program stream video (.mpg)" do
      org = create(:organization)
      uploader = create(:user, organization: org)
      asset = build(:media_asset, organization: org, uploaded_by: uploader, content_kind: nil)
      asset.file.attach(
        io: StringIO.new("x"),
        filename: "clip.mpg",
        content_type: "video/mpeg"
      )

      expect(asset).to be_valid
      expect(asset.content_kind).to eq("video")
    end

    it "accepts QuickTime video (.mov)" do
      org = create(:organization)
      uploader = create(:user, organization: org)
      asset = build(:media_asset, organization: org, uploaded_by: uploader, content_kind: nil)
      asset.file.attach(
        io: StringIO.new("x"),
        filename: "clip.mov",
        content_type: "video/quicktime"
      )

      expect(asset).to be_valid
      expect(asset.content_kind).to eq("video")
    end

    it "rejects files larger than 1 GiB" do
      asset = build(:media_asset)
      asset.file.attach(
        io: StringIO.new("x"),
        filename: "large.mp4",
        content_type: "video/mp4"
      )
      allow(asset.file).to receive(:byte_size).and_return(MediaAsset::MAX_FILE_SIZE + 1)

      expect(asset).not_to be_valid
      expect(asset.errors[:file]).to be_present
    end

    it "requires commercial content_type and visibility" do
      asset = build(:media_asset, :with_png_file, content_type: nil, visibility: nil)
      expect(asset).not_to be_valid
      expect(asset.errors[:content_type]).to be_present
      expect(asset.errors[:visibility]).to be_present
    end
  end

  describe "processing_status" do
    it "defaults to pending" do
      asset = build(:media_asset, :with_png_file)
      expect(asset.processing_status).to eq("pending")
    end
  end

  describe "#content_validated?" do
    it "is false when both columns are empty" do
      asset = create(:media_asset, :with_png_file)
      expect(asset.content_validated?).to be false
    end

    it "is false when only the timestamp is set" do
      asset = create(:media_asset, :with_png_file, content_validated_at: Time.current)
      expect(asset.content_validated?).to be false
    end

    it "is true when timestamp and user are both set" do
      asset = create(:media_asset, :with_png_file, :content_validated)
      expect(asset.content_validated?).to be true
      expect(asset.content_validated_by).to eq(asset.uploaded_by)
    end
  end

  describe "associations" do
    it "belongs to organization and optional uploader" do
      org = create(:organization)
      user = create(:user, organization: org)
      asset = create(:media_asset, :with_png_file, organization: org, uploaded_by: user)
      expect(asset.organization).to eq(org)
      expect(asset.uploaded_by).to eq(user)
    end
  end

  describe "upload processing" do
    it "enqueues metadata processing after a valid upload" do
      asset = build(:media_asset, :with_png_file)

      expect { asset.save! }.to have_enqueued_job(ProcessMediaMetadataJob).with { |id| id.present? }
    end
  end

  describe "neutral theme auto-place" do
    let(:organization) { create(:organization, :operator) }
    let(:user) { create(:user, :manager, organization: organization) }
    let(:theme) { ServiceThemes::Create.call(organization: organization, name: "Салон") }

    before { allow(ProcessMediaMetadataJob).to receive(:perform_later) }

    it "enqueues finalize when processing becomes ready" do
      asset = create(:media_asset, :with_mp4_file, :with_broadcast_ts,
        organization: organization,
        content_type: "neutral",
        visibility: "network",
        uploaded_by: user,
        processing_status: :processing,
        metadata: {
          ServiceThemes::FinalizeNeutralUpload::INTENT_KEY => {
            "theme_id" => theme.id,
            "role" => "neutral"
          }
        })
      allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
      allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
      allow(Turbo::StreamsChannel).to receive(:broadcast_remove_to)

      expect {
        asset.update!(processing_status: :ready, duration_seconds: 12)
      }.to have_enqueued_job(ServiceThemes::FinalizeNeutralUploadJob).with(asset.id)

      perform_enqueued_jobs only: ServiceThemes::FinalizeNeutralUploadJob

      expect(asset.reload).to be_content_validated
      expect(theme.neutral_rotation.rotation_items.find_by(media_asset: asset)).to be_present
    end
  end

  describe "processing flash broadcast" do
    let(:organization) { create(:organization) }

    before { allow(ProcessMediaMetadataJob).to receive(:perform_later) }

    it "updates flash when status becomes ready" do
      asset = create(:media_asset, :with_png_file, organization: organization, processing_status: :processing)
      allow(asset).to receive(:broadcast_replace_to)
      allow(asset).to receive(:broadcast_update_to)

      asset.update!(processing_status: :ready, duration_seconds: 12)

      expect(asset).to have_received(:broadcast_update_to).with(
        [ organization, :media_library ],
        hash_including(
          target: "flash",
          partial: "shared/flash_alert",
          locals: hash_including(
            type: :notice,
            message: I18n.t("media_assets.create.ready")
          )
        )
      )
    end

    it "does not update flash when status becomes processing" do
      asset = create(:media_asset, :with_png_file, organization: organization, processing_status: :pending)
      allow(asset).to receive(:broadcast_replace_to)
      allow(asset).to receive(:broadcast_update_to)

      asset.update!(processing_status: :processing)

      expect(asset).not_to have_received(:broadcast_update_to).with(
        [ organization, :media_library ],
        hash_including(target: "flash")
      )
    end

    it "broadcasts processing status so admin theme folders can refresh" do
      asset = create(:media_asset, :with_png_file, organization: organization, processing_status: :processing)
      allow(asset).to receive(:broadcast_replace_to)
      allow(asset).to receive(:broadcast_update_to)

      asset.update!(processing_status: :ready, duration_seconds: 12)

      expect(asset).to have_received(:broadcast_update_to).with(
        [ organization, :media_library ],
        hash_including(
          target: ActionView::RecordIdentifier.dom_id(asset, :processing_status),
          html: I18n.t("enums.media_asset.processing_status.ready")
        )
      )
    end
  end

  describe "measured duration regen" do
    include ActiveJob::TestHelper
    include ActiveSupport::Testing::TimeHelpers

    around do |example|
      travel_to(Time.utc(2026, 9, 2, 12, 0, 0), &example)
    end

    it "enqueues regen for stations using a commercial rotation after duration_ms is written" do
      station = create_playlist_station!
      screen = create(:screen, station: station)
      org = create(:organization, :client)
      filler = create_clip_rotation!(organization: org)
      ads = create(:rotation, organization: org)
      video = create(
        :media_asset, :ready, :content_validated, :with_mp4_file, :with_broadcast_ts,
        organization: org, duration_seconds: 10
      )
      create(:rotation_item, rotation: ads, media_asset: video, display_duration_seconds: 10)
      create_cyclic_portrait!(station, filler_rotation: filler)
      occupy_with_clips!(
        screen: screen,
        organization: org,
        rotation: ads,
        starts_at: Time.find_zone!("Asia/Krasnoyarsk").local(2026, 9, 2, 9, 0, 0),
        ends_at: Time.find_zone!("Asia/Krasnoyarsk").local(2026, 9, 2, 21, 0, 0)
      )
      clear_enqueued_jobs

      expect {
        video.update!(duration_ms: 10_040)
      }.to have_enqueued_job(Playlists::GenerateForDateJob)
    end

    it "enqueues regen when duration_seconds changes while duration_ms is still nil" do
      station = create_playlist_station!
      screen = create(:screen, station: station)
      org = create(:organization, :client)
      filler = create_clip_rotation!(organization: org)
      ads = create(:rotation, organization: org)
      video = create(
        :media_asset, :ready, :content_validated, :with_mp4_file, :with_broadcast_ts,
        organization: org, duration_seconds: 10
      )
      create(:rotation_item, rotation: ads, media_asset: video, display_duration_seconds: 10)
      create_cyclic_portrait!(station, filler_rotation: filler)
      occupy_with_clips!(
        screen: screen,
        organization: org,
        rotation: ads,
        starts_at: Time.find_zone!("Asia/Krasnoyarsk").local(2026, 9, 2, 9, 0, 0),
        ends_at: Time.find_zone!("Asia/Krasnoyarsk").local(2026, 9, 2, 21, 0, 0)
      )
      clear_enqueued_jobs

      expect {
        video.update!(duration_seconds: 12)
      }.to have_enqueued_job(Playlists::GenerateForDateJob)
    end
  end

  describe "destroy" do
    it "removes rotation items and keeps the rotation and its other clips" do
      asset = create(:media_asset, :ready, :content_validated, :with_png_file)
      rotation = create(:rotation, organization: asset.organization)
      item = create(:rotation_item, rotation: rotation, media_asset: asset)
      sibling_asset = create(:media_asset, :ready, :content_validated, :with_png_file, organization: asset.organization)
      sibling = create(:rotation_item, rotation: rotation, media_asset: sibling_asset)

      asset.destroy!

      expect(Rotation.exists?(rotation.id)).to be true
      expect(RotationItem.exists?(item.id)).to be false
      expect(RotationItem.exists?(sibling.id)).to be true
    end

    it "removes a service theme clip and keeps the theme and its folder" do
      theme = create(:service_theme)
      asset = create(:media_asset, :ready, :content_validated, :with_png_file,
        organization: theme.organization, content_type: "service", visibility: "network")
      item = create(:rotation_item, rotation: theme.welcome_rotation, media_asset: asset)

      asset.destroy!

      expect(ServiceTheme.exists?(theme.id)).to be true
      expect(Rotation.exists?(theme.welcome_rotation_id)).to be true
      expect(RotationItem.exists?(item.id)).to be false
    end

    it "clears an order clip pointer and keeps the order plus its other clips" do
      asset = create(:media_asset, :ready, :content_validated, :with_png_file)
      order = create(:advertising_order, organization: asset.organization, media_asset: asset)
      sibling_asset = create(:media_asset, :ready, :content_validated, :with_png_file, organization: asset.organization)
      sibling = create(:rotation_item, rotation: order.rotation, media_asset: sibling_asset)
      create(:rotation_item, rotation: order.rotation, media_asset: asset)
      untouched = create(:advertising_order)
      untouched_asset_id = untouched.media_asset_id

      asset.destroy!

      expect(AdvertisingOrder.exists?(order.id)).to be true
      expect(order.reload.media_asset_id).to be_nil
      expect(Rotation.exists?(order.rotation_id)).to be true
      expect(RotationItem.exists?(sibling.id)).to be true
      expect(untouched.reload.media_asset_id).to eq(untouched_asset_id)
    end

    it "keeps an order pointer that names a different asset" do
      order = create(:advertising_order)
      asset = create(:media_asset, :ready, :content_validated, :with_png_file, organization: order.organization)
      create(:rotation_item, rotation: order.rotation, media_asset: asset)
      pointed_id = order.media_asset_id

      asset.destroy!

      expect(order.reload.media_asset_id).to eq(pointed_id)
      expect(order.rotation.rotation_items.where(media_asset_id: asset.id)).to be_empty
    end

    it "deletes play logs for the asset and leaves other logs" do
      asset = create(:media_asset, :ready, :with_png_file)
      log = create(:play_log, media_asset: asset, organization: asset.organization)
      other = create(:play_log)

      asset.destroy!

      expect(PlayLog.exists?(log.id)).to be false
      expect(PlayLog.exists?(other.id)).to be true
    end

    it "deletes playlist rows, keeps the playlist, and enqueues regen" do
      asset = create(:media_asset, :ready, :with_png_file)
      playlist = create(:playlist, fingerprint: "stale")
      item = create(:playlist_item, playlist: playlist, media_asset: asset, position: 1)
      join_id = item.playlist_item_screens.pick(:id)
      sibling = create(:playlist_item, playlist: playlist, position: 2)

      expect { asset.destroy! }.to have_enqueued_job(Playlists::GenerateForDateJob).at_least(:once)

      expect(Playlist.exists?(playlist.id)).to be true
      expect(playlist.reload).to be_current
      expect(playlist.fingerprint).to be_nil
      expect(PlaylistItem.exists?(item.id)).to be false
      expect(PlaylistItemScreen.exists?(join_id)).to be false
      expect(PlaylistItem.exists?(sibling.id)).to be true
    end

    it "invalidates a stored package snapshot after deleting on-air media" do
      asset = create(:media_asset, :ready, :with_png_file)
      playlist = create(:playlist, fingerprint: "ready")
      create(:playlist_item, playlist: playlist, media_asset: asset, position: 1)
      StationPackageSnapshot.create!(
        station: playlist.station,
        api_version: "v2",
        validity_key: "ready",
        etag: "a" * 64,
        payload: { "entries_json" => "[]" }
      )

      asset.destroy!

      expect(Playlists::PackageSnapshot.validity(station: playlist.station, api_version: "v2")).to be_nil
    end

    it "does not enqueue playlist regen when the asset is not on air" do
      asset = create(:media_asset, :ready, :content_validated, :with_png_file)
      rotation = create(:rotation, organization: asset.organization)
      create(:rotation_item, rotation: rotation, media_asset: asset)

      expect { asset.destroy! }.not_to have_enqueued_job(Playlists::GenerateForDateJob)
      expect(Rotation.exists?(rotation.id)).to be true
    end
  end
end
