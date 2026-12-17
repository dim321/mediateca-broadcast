# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin service themes", type: :request do
  let(:operator_org) { create(:organization, :operator) }
  let(:operator) { create(:user, :manager, organization: operator_org) }
  let(:client) { create(:organization, :client) }
  let(:client_user) { create(:user, :manager, organization: client) }

  describe "authentication" do
    it "redirects guests to login" do
      get admin_service_themes_path

      expect(response).to redirect_to(login_path)
    end

    it "denies client organization users" do
      sign_in_as(client_user)
      get admin_service_themes_path

      expect(response).to redirect_to(login_path)
    end
  end

  context "when signed in as operator" do
    before { sign_in_as(operator) }

    it "renders the Flowbite index, not daisyUI chrome" do
      create(:service_theme, organization: operator_org, name: "Салон красоты")

      get admin_service_themes_path

      expect(response).to have_http_status(:success)
      expect(response.body).to include("Салон красоты")
      expect(response.body).to include("/assets/admin-")
      expect(response.body).to include(I18n.t("admin.nav.groups.service_library"))
      expect(response.body).not_to include("app-container")
      expect(response.body).not_to include('class="btn')
    end

    it "creates a theme with five empty system-managed rotations (AE1)" do
      expect {
        post admin_service_themes_path, params: { service_theme: { name: "  Салон красоты  " } }
      }.to change(ServiceTheme, :count).by(1)
        .and change(Rotation, :count).by(5)

      theme = ServiceTheme.find_by!(name: "Салон красоты")
      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(theme.organization).to eq(operator_org)
      expect(theme).to be_video
      expect(theme.rotations).to all(be_system_managed)
      expect(theme.rotations.map { |rotation| rotation.rotation_items.count }).to all(eq(0))
    end

    it "renders a video/audio switch that defaults to video" do
      get new_admin_service_theme_path

      expect(response).to have_http_status(:success)
      document = Nokogiri::HTML(response.body)
      video = document.at_css('input[type="radio"][name="service_theme[medium]"][value="video"]')
      audio = document.at_css('input[type="radio"][name="service_theme[medium]"][value="audio"]')
      expect(video["checked"]).to eq("checked")
      expect(audio["checked"]).to be_nil
      expect(response.body).to include(I18n.t("admin.service_themes.medium_hint"))
    end

    it "creates an audio theme" do
      expect {
        post admin_service_themes_path, params: { service_theme: { name: "Голос зала", medium: "audio" } }
      }.to change(ServiceTheme, :count).by(1)

      theme = ServiceTheme.find_by!(name: "Голос зала")
      expect(theme).to be_audio
      expect(response).to redirect_to(admin_service_theme_path(theme))
    end

    it "rejects an unknown medium" do
      expect {
        post admin_service_themes_path, params: { service_theme: { name: "Салон", medium: "image" } }
      }.not_to change(ServiceTheme, :count)

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "rejects a duplicate name with 422" do
      create(:service_theme, organization: operator_org, name: "Салон красоты")

      expect {
        post admin_service_themes_path, params: { service_theme: { name: "Салон красоты" } }
      }.not_to change(ServiceTheme, :count)

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "shows five folders on the theme" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")

      get admin_service_theme_path(theme)

      expect(response).to have_http_status(:success)
      expect(response.body).to include("Рыбный отдел")
      expect(response.body).to include(I18n.t("enums.broadcast_portrait_block.kind.service_header_start"))
      expect(response.body).to include(I18n.t("enums.broadcast_portrait_block.kind.service_welcome"))
      expect(response.body).to include(I18n.t("enums.broadcast_portrait_block.kind.service_close"))
      expect(response.body).to include(I18n.t("admin.service_themes.folder_labels.neutral"))
    end

    it "embeds hidden service content type and network visibility on clip upload" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")

      get admin_service_theme_path(theme)

      expect(response).to have_http_status(:success)
      expect(response.body).to include('name="clip[content_type]"')
      expect(response.body).to include('value="service"')
      expect(response.body).to include('name="clip[visibility]"')
      expect(response.body).to include('value="network"')
    end

    it "offers a multi-file clip upload field with concurrency-limited direct uploads" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")

      get admin_service_theme_path(theme)

      expect(response).to have_http_status(:success)
      document = Nokogiri::HTML(response.body)
      form = document.at_css("#clip_file_header_start")&.ancestors("form")&.first
      file_input = form.at_css('input[type="file"][name="clip[file]"]')

      expect(form["data-controller"]).to eq("clip-upload")
      expect(form["data-clip-upload-max-files-value"]).to eq("20")
      expect(form["data-action"]).to include("submit->clip-upload#submit")
      expect(file_input["multiple"]).to eq("multiple")
      expect(file_input["data-clip-upload-target"]).to eq("input")
      expect(response.body).to include(
        I18n.t("admin.service_themes.upload_progress"),
        I18n.t("admin.service_themes.upload_too_many")
      )
    end

    it "limits multi-file DirectUpload concurrency to two" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")

      get admin_service_theme_path(theme)

      form = Nokogiri::HTML(response.body).at_css("#clip_file_header_start")&.ancestors("form")&.first

      expect(form["data-clip-upload-concurrency-value"]).to eq("2")
      expect(I18n.t("admin.service_themes.upload_multiple_hint")).to include("по два файла")
      expect(I18n.t("admin.service_themes.upload_multiple_hint", locale: :en)).to include("two at a time")
    end

    it "auto-starts neutral folder uploads without a separate upload button" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")

      get admin_service_theme_path(theme)

      document = Nokogiri::HTML(response.body)
      service_form = document.at_css("#clip_file_header_start")&.ancestors("form")&.first
      form = document.at_css("#clip_file_neutral")&.ancestors("form")&.first

      expect(service_form["data-clip-upload-auto-start-value"]).to eq("false")
      expect(service_form.at_css('input[type="submit"]')).to be_present
      expect(form["data-clip-upload-auto-start-value"]).to eq("true")
      expect(form["data-clip-upload-success-path-value"]).to eq("/admin/service_themes/\\d+")
      expect(form.at_css('input[type="submit"]')).to be_nil
      expect(form.at_css('input[name="role"]')["value"]).to eq("neutral")
      expect(form.at_css('input[name="clip[content_type]"]')["value"]).to eq("neutral")
    end

    it "leaves media-library auto-commit off the theme upload forms" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")

      get admin_service_theme_path(theme)

      document = Nokogiri::HTML(response.body)
      service_form = document.at_css("#clip_file_header_start")&.ancestors("form")&.first
      form = document.at_css("#clip_file_neutral")&.ancestors("form")&.first

      expect(service_form["data-clip-upload-commit-when-stored-value"]).to be_nil
      expect(form["data-clip-upload-commit-when-stored-value"]).to be_nil
    end

    it "points the clip file field at direct upload" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")

      get admin_service_theme_path(theme)

      document = Nokogiri::HTML(response.body)
      form = document.at_css("#clip_file_header_start")&.ancestors("form")&.first
      file_input = form.at_css('input[type="file"][name="clip[file]"]')

      expect(file_input["data-direct-upload-url"]).to end_with(rails_direct_uploads_path)
      expect(response.body).to include("@rails/activestorage")
    end

    it "places the multi-file upload hint beside the file label" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")

      get admin_service_theme_path(theme)

      document = Nokogiri::HTML(response.body)
      form = document.at_css("#clip_file_header_start")&.ancestors("form")&.first
      file_input = form.at_css('input[type="file"][name="clip[file]"]')
      file_label = form.at_css('label[for="clip_file_header_start"]')
      hint = I18n.t("admin.service_themes.upload_multiple_hint")

      expect(file_label.text).to include(hint)
      expect(file_input.next_element&.text).not_to include(hint)
    end

    def direct_upload_blob(filename:, byte_size:, content_type:, body: nil)
      payload = body || File.binread(Rails.root.join("spec/fixtures/files/clip.mp4"))
      blob = ActiveStorage::Blob.create_before_direct_upload!(
        filename: filename,
        byte_size: byte_size,
        checksum: Digest::MD5.base64digest(payload),
        content_type: content_type
      )
      blob.upload_without_unfurling(StringIO.new(payload))
      blob
    end

    it "uploads a service clip without adding it to the theme folder" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      video = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")

      expect {
        post admin_service_theme_clips_path(theme), params: { role: "welcome", clip: { file: video } }
      }.to change(MediaAsset, :count).by(1)
        .and not_change { theme.welcome_rotation.rotation_items.count }

      asset = MediaAsset.last
      expect(response).to redirect_to(admin_media_asset_path(asset))
      expect(asset).to have_attributes(
        content_type: "service",
        visibility: "network",
        organization: operator_org
      )
    end

    it "accepts a neutral upload and stays on the theme until processing finishes" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      video = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")

      expect {
        post admin_service_theme_clips_path(theme), params: { role: "neutral", clip: { file: video } }
      }.to change(MediaAsset, :count).by(1)
        .and not_change { theme.neutral_rotation.rotation_items.count }

      asset = MediaAsset.last
      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:notice]).to eq(I18n.t("admin.service_themes.neutral_upload_accepted"))
      expect(asset).to have_attributes(
        content_type: "neutral",
        visibility: "network",
        organization: operator_org
      )
      expect(asset.metadata[ServiceThemes::FinalizeNeutralUpload::INTENT_KEY]).to include(
        "theme_id" => theme.id,
        "role" => "neutral"
      )
    end

    it "creates a service clip from an already uploaded blob" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      video = File.binread(Rails.root.join("spec/fixtures/files/clip.mp4"))
      blob = direct_upload_blob(filename: "clip.mp4", byte_size: video.bytesize, content_type: "video/mp4", body: video)

      expect {
        post admin_service_theme_clips_path(theme), params: { role: "welcome", clip: { file: blob.signed_id } }
      }.to change(MediaAsset, :count).by(1)
        .and not_change(ActiveStorage::Blob, :count)
        .and not_change { theme.welcome_rotation.rotation_items.count }

      asset = MediaAsset.last
      expect(response).to redirect_to(admin_media_asset_path(asset))
      expect(asset.file.blob).to eq(blob)
      expect(asset).to have_attributes(
        content_type: "service",
        visibility: "network",
        organization: operator_org,
        content_kind: "video"
      )
    end

    it "rejects a direct-uploaded blob over the size limit" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      blob = direct_upload_blob(
        filename: "huge.mp4",
        byte_size: MediaAsset::MAX_FILE_SIZE + 1,
        content_type: "video/mp4"
      )

      expect {
        post admin_service_theme_clips_path(theme), params: { role: "welcome", clip: { file: blob.signed_id } }
      }.not_to change(MediaAsset, :count)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:alert]).to include(
        I18n.t("activerecord.errors.models.media_asset.attributes.file.too_large", max_size: MediaAsset::MAX_FILE_SIZE)
      )
    end

    it "rejects a direct-uploaded blob with an unsupported content type" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      body = "note"
      blob = direct_upload_blob(filename: "notes.txt", byte_size: body.bytesize, content_type: "text/plain", body: body)

      expect {
        post admin_service_theme_clips_path(theme), params: { role: "welcome", clip: { file: blob.signed_id } }
      }.not_to change(MediaAsset, :count)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:alert]).to include(I18n.t("activerecord.errors.models.media_asset.attributes.file.unsupported_type"))
    end

    it "rejects a direct-uploaded blob of the other medium" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      audio = File.binread(Rails.root.join("spec/fixtures/files/clip.mp3"))
      blob = direct_upload_blob(filename: "clip.mp3", byte_size: audio.bytesize, content_type: "audio/mpeg", body: audio)

      expect {
        post admin_service_theme_clips_path(theme), params: { role: "welcome", clip: { file: blob.signed_id } }
      }.not_to change(MediaAsset, :count)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:alert]).to include(I18n.t("activerecord.errors.models.media_asset.attributes.file.wrong_medium"))
    end

    it "rejects an unusable blob signed id" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")

      expect {
        post admin_service_theme_clips_path(theme), params: { role: "welcome", clip: { file: "not-a-signed-id" } }
      }.not_to change(MediaAsset, :count)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:alert]).to include(I18n.t("activerecord.errors.models.media_asset.attributes.file.blank"))
    end

    it "keeps the single-file upload contract when several files arrive in one request" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      first = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")
      second = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")

      expect {
        post admin_service_theme_clips_path(theme),
          params: { role: "welcome", clip: { file: [ first, second ] } }
      }.to change(MediaAsset, :count).by(1)

      expect(response).to redirect_to(admin_media_asset_path(MediaAsset.last))
    end

    it "offers only video clips in a video theme folder" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Экран")
      video = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)
      audio = create(:media_asset, :ready, :with_mp3_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)
      image = create(:media_asset, :ready, :with_png_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)

      get admin_service_theme_path(theme)

      expect(response.body).to include(ServiceTheme::FILE_ACCEPT.fetch("video"))
      expect(response.body).to include(%(value="#{video.id}"))
      expect(response.body).not_to include(%(value="#{audio.id}"))
      expect(response.body).not_to include(%(value="#{image.id}"))
      expect(response.body).not_to include("audio/")
    end

    it "offers only audio clips in an audio theme folder" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Голос", medium: "audio")
      video = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)
      audio = create(:media_asset, :ready, :with_mp3_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)

      get admin_service_theme_path(theme)

      expect(response.body).to include(ServiceTheme::FILE_ACCEPT.fetch("audio"))
      expect(response.body).to include(%(value="#{audio.id}"))
      expect(response.body).not_to include(%(value="#{video.id}"))
      expect(response.body).not_to include("video/mp4")
    end

    it "refuses to upload a file of the other medium" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      audio = fixture_file_upload("spec/fixtures/files/clip.mp3", "audio/mpeg")

      expect {
        post admin_service_theme_clips_path(theme), params: { role: "welcome", clip: { file: audio } }
      }.not_to change(MediaAsset, :count)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:alert]).to include(I18n.t("activerecord.errors.models.media_asset.attributes.file.wrong_medium"))
    end

    it "refuses to place a clip of the other medium" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      audio = create(:media_asset, :ready, :with_mp3_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)

      expect {
        post place_admin_service_theme_clips_path(theme), params: { role: "welcome", media_asset_id: audio.id }
      }.not_to change(RotationItem, :count)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:alert]).to eq(I18n.t("service_themes.errors.wrong_medium"))
    end

    it "places a validated service clip into a theme folder" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      asset = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)

      expect {
        post place_admin_service_theme_clips_path(theme), params: { role: "welcome", media_asset_id: asset.id }
      }.to change { theme.welcome_rotation.rotation_items.count }.by(1)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(theme.welcome_rotation.rotation_items.find_by(media_asset: asset)).to be_present
    end

    it "adds the clip to the folder list without reloading the page" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      asset = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)

      post place_admin_service_theme_clips_path(theme),
        params: { role: "welcome", media_asset_id: asset.id },
        as: :turbo_stream

      item = theme.welcome_rotation.rotation_items.find_by!(media_asset: asset)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq(Mime[:turbo_stream].to_s)
      expect(response.body).to include(%(target="#{ActionView::RecordIdentifier.dom_id(theme.welcome_rotation, :clips)}"))
      expect(response.body).to include(admin_service_theme_clip_path(theme, item))
      expect(response.body).to include('data-animate="enter"')
      expect(response.body).to include(I18n.t("admin.service_themes.clip_placed"))
      expect(response.body).not_to include(%(value="#{asset.id}"))
    end

    it "replaces the folder list so parallel places cannot drop an earlier row" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      first = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)
      theme.welcome_rotation.rotation_items.create!(media_asset: first)
      asset = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)

      post place_admin_service_theme_clips_path(theme),
        params: { role: "welcome", media_asset_id: asset.id },
        as: :turbo_stream

      item = theme.welcome_rotation.rotation_items.find_by!(media_asset: asset)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(%(action="replace"))
      expect(response.body).to include(%(target="#{ActionView::RecordIdentifier.dom_id(theme.welcome_rotation, :clips)}"))
      expect(response.body).to include(admin_service_theme_clip_path(theme, item))
      expect(response.body).to include(admin_media_asset_path(first))
      expect(response.body).to include('data-animate="enter"')
    end

    it "shows a remove-from-folder button beside each clip" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      asset = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)
      item = theme.welcome_rotation.rotation_items.create!(media_asset: asset)

      get admin_service_theme_path(theme)

      expect(response).to have_http_status(:success)
      expect(response.body).to include('data-controller="folder-clips"')
      expect(response.body).to include(I18n.t("admin.service_themes.remove_submit"))
      expect(response.body).to include(admin_service_theme_clip_path(theme, item))
      form = Nokogiri::HTML(response.body).at_css(%(form[action="#{admin_service_theme_clip_path(theme, item)}"]))
      expect(form["data-turbo-confirm"]).to be_nil
      expect(form.css("[data-turbo-confirm]")).to be_empty
    end

    it "removes a clip from a theme folder and keeps the media asset" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      asset = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)
      item = theme.welcome_rotation.rotation_items.create!(media_asset: asset)

      expect {
        delete admin_service_theme_clip_path(theme, item)
      }.to change { theme.welcome_rotation.rotation_items.count }.by(-1)
        .and not_change(MediaAsset, :count)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:notice]).to eq(I18n.t("admin.service_themes.clip_removed"))
      expect(MediaAsset.find_by(id: asset.id)).to eq(asset)
    end

    it "refreshes the folder list in place without a confirmation step" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      asset = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)
      item = theme.welcome_rotation.rotation_items.create!(media_asset: asset)

      delete admin_service_theme_clip_path(theme, item), as: :turbo_stream

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq(Mime[:turbo_stream].to_s)
      expect(response.body).to include(%(action="remove"))
      expect(response.body).to include(%(target="#{ActionView::RecordIdentifier.dom_id(item)}"))
      expect(response.body).to include(%(value="#{asset.id}"))
      expect(response.body).not_to include(admin_service_theme_clip_path(theme, item))
    end

    it "refuses to remove a clip that belongs to another theme" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      other = ServiceThemes::Create.call(organization: operator_org, name: "Рыбный отдел")
      asset = create(:media_asset, :ready, :with_mp4_file, :content_validated,
        organization: operator_org, content_type: :service, visibility: :network)
      foreign = other.welcome_rotation.rotation_items.create!(media_asset: asset)

      expect {
        delete admin_service_theme_clip_path(theme, foreign)
      }.not_to change(RotationItem, :count)

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(flash[:alert]).to eq(I18n.t("admin.service_themes.clip_not_in_folder"))
    end

    it "shows clip duration instead of processing status in the folder file list" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      asset = create(:media_asset, :with_mp4_file, :content_validated, content_type: :service, processing_status: :processing,
        organization: operator_org, duration_seconds: 47)
      theme.welcome_rotation.rotation_items.create!(media_asset: asset)

      get admin_service_theme_path(theme)

      expect(response).to have_http_status(:success)
      expect(response.body).to include(I18n.t("admin.service_themes.clip_duration"))
      expect(response.body).to include(I18n.t("admin.service_themes.clip_duration_seconds", count: 47))
      expect(response.body).to include(ActionView::RecordIdentifier.dom_id(asset, :duration))
      expect(response.body).not_to include(MediaAsset.human_attribute_name(:processing_status))
      expect(response.body).to include("turbo-cable-stream-source")
      # Full-page meta refresh used to abort in-flight multi-file DirectUploads.
      expect(response.body).not_to include('http-equiv="refresh"')
    end

    it "does not full-page refresh while clips process — Turbo Streams update the folder" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      asset = create(:media_asset, :with_mp4_file, :ready, :content_validated, content_type: :service, organization: operator_org)
      theme.welcome_rotation.rotation_items.create!(media_asset: asset)

      get admin_service_theme_path(theme)

      expect(response).to have_http_status(:success)
      expect(response.body).to include("turbo-cable-stream-source")
      expect(response.body).not_to include('http-equiv="refresh"')
    end

    it "updates a theme name" do
      theme = create(:service_theme, organization: operator_org, name: "Салон")

      patch admin_service_theme_path(theme), params: { service_theme: { name: "  Рыбный отдел  " } }

      expect(response).to redirect_to(admin_service_theme_path(theme))
      expect(theme.reload.name).to eq("Рыбный отдел")
    end

    it "keeps the medium when the name is edited" do
      theme = create(:service_theme, organization: operator_org, name: "Салон", medium: "audio")

      patch admin_service_theme_path(theme), params: { service_theme: { name: "Голос", medium: "video" } }

      expect(theme.reload).to have_attributes(name: "Голос", medium: "audio")
    end

    it "destroys an unused theme and its rotations" do
      theme = ServiceThemes::Create.call(organization: operator_org, name: "Салон")
      rotation_ids = theme.rotations.map(&:id)

      expect {
        delete admin_service_theme_path(theme)
      }.to change(ServiceTheme, :count).by(-1)

      expect(Rotation.where(id: rotation_ids)).to be_empty
      expect(response).to redirect_to(admin_service_themes_path)
    end

    it "restricts destroy when a portrait uses the theme (AE8)" do
      theme = create(:service_theme, organization: operator_org)
      create(:broadcast_portrait, :for_screen, service_theme: theme)

      expect {
        delete admin_service_theme_path(theme)
      }.not_to change(ServiceTheme, :count)

      expect(response).to redirect_to(admin_service_themes_path)
      expect(flash[:alert]).to eq(I18n.t("admin.service_themes.destroy_restricted"))
      expect(theme.reload).to be_persisted
    end

    it "does not 500 when q is a scalar" do
      get admin_service_themes_path, params: { q: "notahash" }

      expect(response).to have_http_status(:success)
    end
  end
end
