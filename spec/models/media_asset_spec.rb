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
#  duration_seconds        :integer
#  metadata                :jsonb            not null
#  processing_status       :string           default("pending"), not null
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
end
