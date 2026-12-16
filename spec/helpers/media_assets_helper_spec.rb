# frozen_string_literal: true

require "rails_helper"

RSpec.describe MediaAssetsHelper, type: :helper do
  let(:organization) { create(:organization) }
  let(:user) { create(:user, organization: organization) }

  describe "#media_asset_broadcast_placeholder" do
    it "returns N/A for non-video" do
      asset = create(:media_asset, :with_png_file, :ready, organization: organization, uploaded_by: user)
      expect(helper.media_asset_broadcast_placeholder(asset)).to eq(I18n.t("media_assets.index.broadcast_na"))
    end

    it "returns Processing… for video without broadcast_file while processing" do
      asset = create(:media_asset, :with_mp4_file, organization: organization, uploaded_by: user, processing_status: "processing")
      expect(helper.media_asset_broadcast_placeholder(asset)).to eq(I18n.t("media_assets.index.broadcast_processing"))
    end

    it "returns humanized status for failed video without broadcast_file" do
      asset = create(:media_asset, :with_mp4_file, organization: organization, uploaded_by: user, processing_status: "failed")
      expect(helper.media_asset_broadcast_placeholder(asset)).to eq("Failed")
    end
  end

  describe "#media_asset_broadcast_cell" do
    it "links to broadcast_file when attached" do
      asset = create(:media_asset, :with_mp4_file, :with_broadcast_ts, :ready, organization: organization, uploaded_by: user)
      html = helper.media_asset_broadcast_cell(asset)
      expect(html).to include("source.ts")
      expect(html).to include("disposition=attachment")
    end

    it "shows placeholder text when broadcast_file missing" do
      asset = create(:media_asset, :with_png_file, :ready, organization: organization, uploaded_by: user)
      expect(helper.media_asset_broadcast_cell(asset)).to eq(I18n.t("media_assets.index.broadcast_na"))
    end
  end

  describe "#media_asset_source_link" do
    it "links to the original file" do
      asset = create(:media_asset, :with_png_file, :ready, organization: organization, uploaded_by: user)
      html = helper.media_asset_source_link(asset)
      expect(html).to include("1x1.png")
      expect(html).to include(media_asset_path(asset))
      expect(html).not_to include("disposition=attachment")
    end
  end

  describe "#media_asset_broadcast_probe_summary" do
    it "renders dimensions, SAR, and DAR when metadata is present" do
      asset = create(
        :media_asset,
        :with_mp4_file,
        :ready,
        organization: organization,
        uploaded_by: user,
        metadata: {
          "broadcast_file" => {
            "width" => 1080,
            "height" => 1920,
            "sample_aspect_ratio" => "1:1",
            "display_aspect_ratio" => "9:16"
          }
        }
      )

      html = helper.media_asset_broadcast_probe_summary(asset)

      expect(html).to include("1080×1920", "SAR 1:1", "DAR 9:16")
      expect(html).to match(/<br\s*\/?>/)
    end

    it "shows an em dash when broadcast_file probe metadata is absent" do
      asset = create(:media_asset, :with_png_file, :ready, organization: organization, uploaded_by: user, metadata: {})

      expect(helper.media_asset_broadcast_probe_summary(asset)).to eq(
        I18n.t("admin.media_assets.broadcast_probe.absent")
      )
    end
  end

  describe "#media_asset_select_label" do
    it "joins source filename and broadcast label" do
      asset = create(:media_asset, :with_mp4_file, :with_broadcast_ts, :ready, organization: organization, uploaded_by: user)
      expect(helper.media_asset_select_label(asset)).to eq(
        "source.mp4 · source.ts · #{I18n.t('media_assets.content_validation.not_validated')}"
      )
    end

    it "appends validated label when content_validated" do
      asset = create(
        :media_asset,
        :with_mp4_file,
        :with_broadcast_ts,
        :ready,
        :content_validated,
        organization: organization,
        uploaded_by: user
      )
      expect(helper.media_asset_select_label(asset)).to eq(
        "source.mp4 · source.ts · #{I18n.t('media_assets.content_validation.validated')}"
      )
    end

    it "joins source filename and Processing… when video is encoding" do
      asset = create(:media_asset, :with_mp4_file, organization: organization, uploaded_by: user, processing_status: "processing")
      expect(helper.media_asset_select_label(asset)).to eq(
        "source.mp4 · #{I18n.t('media_assets.index.broadcast_processing')} · #{I18n.t('media_assets.content_validation.not_validated')}"
      )
    end
  end
end
