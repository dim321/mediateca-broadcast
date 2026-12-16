# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin media asset upload", :js, type: :system do
  let(:operator_org) { create(:organization, :operator) }
  let(:operator) { create(:user, :manager, organization: operator_org, email: "ops@mediateca.test") }
  let(:client_org) { create(:organization, name: "MediaModus ads company") }
  let(:png) { Rails.root.join("spec/fixtures/files/1x1.png") }
  let(:video) { Rails.root.join("spec/fixtures/files/clip.mp4") }

  def sign_in_through_ui
    visit login_path
    fill_in I18n.t("sessions.new.email"), with: operator.email
    fill_in I18n.t("sessions.new.password"), with: "password123456"
    click_button I18n.t("sessions.new.submit")
  end

  def choose_placement
    select client_org.name, from: "media_asset_organization_id"
    select I18n.t("enums.media_asset.content_type.commercial"), from: "media_asset_content_type"
    select I18n.t("enums.media_asset.orientation.landscape"), from: "media_asset_orientation"
    uncheck "media_asset_strip_audio"
  end

  before { sign_in_through_ui }

  it "keeps the upload button and saves one file when storage finishes" do
    visit admin_media_assets_path
    expect(page).to have_button(I18n.t("admin.media_assets.upload_submit"))
    page.execute_script(<<~JS)
      document.querySelector("[data-controller='clip-upload']").dataset.pageToken = "kept"
    JS

    choose_placement
    attach_file "media_asset_file", png

    expect(page).to have_content(I18n.t("admin.media_assets.upload_batch_done", count: 1))
    expect(page).to have_css("#admin_media_assets a", text: "1x1.png")
    expect(page).to have_css("[data-page-token='kept']")
    expect(page).to have_button(I18n.t("admin.media_assets.upload_submit"))

    asset = MediaAsset.order(:id).last
    expect(asset.file.filename.to_s).to eq("1x1.png")
    expect(asset).to have_attributes(
      organization: client_org,
      content_type: "commercial",
      orientation: "landscape",
      strip_audio: false,
      uploaded_by: operator
    )
  end

  it "saves every selected file once all of them are stored" do
    visit admin_media_assets_path
    page.execute_script(<<~JS)
      document.querySelector("[data-controller='clip-upload']").dataset.pageToken = "kept"
    JS
    choose_placement
    attach_file "media_asset_file", [ png, video ]

    expect(page).to have_content(I18n.t("admin.media_assets.upload_batch_done", count: 2))
    expect(page).to have_css("#admin_media_assets a", text: "1x1.png")
    expect(page).to have_css("#admin_media_assets a", text: "clip.mp4")
    expect(page).to have_css("[data-page-token='kept']")

    assets = MediaAsset.order(:id).last(2)
    expect(assets.map { |asset| asset.file.filename.to_s }).to contain_exactly("1x1.png", "clip.mp4")
    expect(assets).to all(
      have_attributes(
        organization: client_org,
        content_type: "commercial",
        orientation: "landscape",
        strip_audio: false,
        uploaded_by: operator
      )
    )
  end
end
