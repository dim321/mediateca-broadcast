# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin media assets", type: :request do
  include StationS3Helpers
  include ActiveJob::TestHelper
  let(:operator_org) { create(:organization, :operator) }
  let(:operator) { create(:user, :manager, organization: operator_org) }
  let(:client_org) { create(:organization) }

  before { sign_in_as(operator) }

  it "keeps measured duration_ms when an operator edits integer duration_seconds" do
    asset = create(:media_asset, :with_mp4_file, :ready, organization: client_org, duration_seconds: 10, duration_ms: 10_040)

    patch admin_media_asset_path(asset), params: { media_asset: { duration_seconds: 12 } }

    expect(response).to have_http_status(:see_other)
    asset.reload
    expect(asset.duration_seconds).to eq(12)
    expect(asset.duration_ms).to eq(10_040)
  end

  it "renders the index with attached Active Storage files" do
    create(:media_asset, :with_png_file, :ready, organization: client_org)

    get admin_media_assets_path

    expect(response).to have_http_status(:success)
    expect(response.body).to include("1x1.png")
  end

  it "shows persisted broadcast_file probe fields on the index" do
    create(
      :media_asset,
      :with_mp4_file,
      :ready,
      organization: client_org,
      metadata: {
        "broadcast_file" => {
          "width" => 1080,
          "height" => 1920,
          "sample_aspect_ratio" => "1:1",
          "display_aspect_ratio" => "9:16"
        }
      }
    )

    get admin_media_assets_path

    expect(response.body).to include(I18n.t("admin.media_assets.broadcast_probe.column"))
    expect(response.body).to include("1080×1920")
    expect(response.body).to include("SAR 1:1")
    expect(response.body).to include("DAR 9:16")
  end

  it "shows an em dash when broadcast_file probe metadata is missing" do
    create(:media_asset, :with_png_file, :ready, organization: client_org, metadata: {})

    get admin_media_assets_path

    expect(response.body).to include(I18n.t("admin.media_assets.broadcast_probe.column"))
    expect(response.body).to include(I18n.t("admin.media_assets.broadcast_probe.absent"))
  end

  it "offers a multi-file upload form with concurrency-limited direct uploads" do
    get admin_media_assets_path

    document = Nokogiri::HTML(response.body)
    form = document.at_css('form[data-controller="clip-upload"]')
    file_input = form.at_css('input[type="file"][name="media_asset[file]"]')

    expect(form["action"]).to eq(admin_media_assets_path)
    expect(form["data-clip-upload-max-files-value"]).to eq("20")
    expect(form["data-clip-upload-file-param-value"]).to eq("media_asset[file]")
    expect(form["data-action"]).to include("submit->clip-upload#submit")
    expect(file_input["multiple"]).to eq("multiple")
    expect(file_input["data-clip-upload-target"]).to eq("input")
    expect(file_input["data-direct-upload-url"]).to end_with(rails_direct_uploads_path)
    expect(response.body).to include(
      "@rails/activestorage",
      I18n.t("admin.media_assets.upload_progress"),
      I18n.t("admin.media_assets.upload_too_many")
    )
  end

  it "limits multi-file DirectUpload concurrency to two" do
    get admin_media_assets_path

    form = Nokogiri::HTML(response.body).at_css('form[data-controller="clip-upload"]')

    expect(form["data-clip-upload-concurrency-value"]).to eq("2")
    expect(I18n.t("admin.media_assets.upload_multiple_hint")).to include("по два файла")
    expect(I18n.t("admin.media_assets.upload_multiple_hint", locale: :en)).to include("two at a time")
  end

  it "keeps an empty library ready for the first uploaded row" do
    get admin_media_assets_path

    expect(response.body).to include('id="admin_media_assets_empty"')
    expect(response.body).to include('id="admin_media_assets_shell"')
    expect(response.body).to include('id="admin_media_assets"')
  end

  it "renders the list body a stream can prepend to" do
    create(:media_asset, :with_png_file, :ready, organization: client_org)

    get admin_media_assets_path

    expect(response.body).to include('id="admin_media_assets"')
    expect(response.body).not_to include('id="admin_media_assets_shell"')
  end

  it "saves the batch when storage finishes and keeps the upload button" do
    get admin_media_assets_path

    form = Nokogiri::HTML(response.body).at_css('form[data-controller="clip-upload"]')

    expect(form["data-clip-upload-commit-when-stored-value"]).to eq("true")
    expect(form.at_css("input[type='submit']")).to be_present
  end

  it "offers QuickTime MOV through the allowlist accept string" do
    get admin_media_assets_path

    document = Nokogiri::HTML(response.body)
    form = document.at_css('form[data-controller="clip-upload"]')
    file_input = form.at_css('input[type="file"][name="media_asset[file]"]')

    expect(file_input["accept"]).to eq(MediaAsset::ALLOWED_CONTENT_TYPES.keys.join(","))
    expect(file_input["accept"]).to include("video/quicktime")
  end

  it "places the multi-file upload hint beside the file label" do
    get admin_media_assets_path

    document = Nokogiri::HTML(response.body)
    form = document.at_css('form[data-controller="clip-upload"]')
    file_input = form.at_css('input[type="file"][name="media_asset[file]"]')
    file_label = form.at_css('label[for="media_asset_file"]')
    hint = I18n.t("admin.media_assets.upload_multiple_hint")

    expect(file_label.text).to include(hint)
    expect(file_input.next_element&.text).not_to include(hint)
  end

  it "defaults organization to the operator and placement to service" do
    get admin_media_assets_path

    document = Nokogiri::HTML(response.body)
    form = document.at_css('form[data-controller="clip-upload"]')
    content_type = form.at_css('select[name="media_asset[content_type]"]')
    organization = form.at_css('select[name="media_asset[organization_id]"]')

    expect(content_type.at_css("option[selected]")["value"]).to eq("service")
    expect(organization.at_css("option[selected]")["value"]).to eq(operator_org.id.to_s)
  end

  it "offers screen format and strip-audio defaults on the upload form" do
    get admin_media_assets_path

    document = Nokogiri::HTML(response.body)
    form = document.at_css('form[data-controller="clip-upload"]')
    orientation = form.at_css('select[name="media_asset[orientation]"]')
    strip_audio = form.at_css('input[type="checkbox"][name="media_asset[strip_audio]"]')

    expect(orientation.at_css("option[selected]")["value"]).to eq("portrait")
    expect(orientation.at_css('option[value="landscape"]')).to be_present
    expect(strip_audio["value"]).to eq("1")
    expect(strip_audio["checked"]).to eq("checked")
    expect(form.at_css('input[type="hidden"][name="media_asset[strip_audio]"]')["value"]).to eq("0")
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

  it "uploads a single media asset for the selected organization" do
    video = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")

    expect {
      post admin_media_assets_path, params: {
        media_asset: {
          organization_id: client_org.id,
          content_type: "service",
          orientation: "landscape",
          strip_audio: "0",
          file: video
        }
      }
    }.to change(MediaAsset, :count).by(1)

    asset = MediaAsset.last
    expect(response).to redirect_to(admin_media_asset_path(asset))
    expect(asset).to have_attributes(
      organization: client_org,
      content_type: "service",
      orientation: "landscape",
      strip_audio: false,
      visibility: "network",
      uploaded_by: operator
    )
    expect(asset.file).to be_attached
  end

  it "defaults orientation to portrait and strip_audio to true when omitted" do
    video = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")

    post admin_media_assets_path, params: {
      media_asset: {
        organization_id: client_org.id,
        content_type: "service",
        file: video
      }
    }

    asset = MediaAsset.last
    expect(asset.orientation).to eq("portrait")
    expect(asset.strip_audio).to be(true)
  end

  it "prepends the new file into the list when the upload asks for a stream" do
    video = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")

    expect {
      post admin_media_assets_path, params: {
        media_asset: {
          organization_id: client_org.id,
          content_type: "service",
          file: video
        }
      }, as: :turbo_stream
    }.to change(MediaAsset, :count).by(1)

    asset = MediaAsset.last
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq(Mime[:turbo_stream].to_s)
    expect(response.body).to include('action="prepend" target="admin_media_assets"')
    expect(response.body).to include('target="admin_media_assets_count"')
    expect(response.body).to include(admin_media_asset_path(asset))
  end

  it "answers a stream upload that cannot be saved without redirecting" do
    post admin_media_assets_path, params: {
      media_asset: {
        organization_id: client_org.id,
        content_type: "service",
        file: "not-a-signed-id"
      }
    }, as: :turbo_stream

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).not_to include("turbo-stream")
  end

  it "creates an asset from an already uploaded blob" do
    video = File.binread(Rails.root.join("spec/fixtures/files/clip.mp4"))
    blob = direct_upload_blob(filename: "clip.mp4", byte_size: video.bytesize, content_type: "video/mp4", body: video)

    expect {
      post admin_media_assets_path, params: {
        media_asset: {
          organization_id: client_org.id,
          content_type: "service",
          file: blob.signed_id
        }
      }
    }.to change(MediaAsset, :count).by(1).and not_change(ActiveStorage::Blob, :count)

    asset = MediaAsset.last
    expect(response).to redirect_to(admin_media_asset_path(asset))
    expect(asset.file.blob).to eq(blob)
    expect(asset).to have_attributes(
      organization: client_org,
      content_type: "service",
      visibility: "network",
      uploaded_by: operator,
      content_kind: "video"
    )
  end

  it "rejects a direct-uploaded blob over the size limit" do
    blob = direct_upload_blob(
      filename: "huge.mp4",
      byte_size: MediaAsset::MAX_FILE_SIZE + 1,
      content_type: "video/mp4"
    )

    expect {
      post admin_media_assets_path, params: {
        media_asset: {
          organization_id: client_org.id,
          content_type: "service",
          file: blob.signed_id
        }
      }
    }.not_to change(MediaAsset, :count)

    expect(response).to redirect_to(admin_media_assets_path)
    expect(flash[:alert]).to include(
      I18n.t("activerecord.errors.models.media_asset.attributes.file.too_large")
    )
  end

  it "rejects a direct-uploaded blob with an unsupported content type" do
    body = "note"
    blob = direct_upload_blob(filename: "notes.txt", byte_size: body.bytesize, content_type: "text/plain", body: body)

    expect {
      post admin_media_assets_path, params: {
        media_asset: {
          organization_id: client_org.id,
          content_type: "own",
          file: blob.signed_id
        }
      }
    }.not_to change(MediaAsset, :count)

    expect(response).to redirect_to(admin_media_assets_path)
    expect(flash[:alert]).to include(
      I18n.t("activerecord.errors.models.media_asset.attributes.file.unsupported_type")
    )
  end

  it "rejects an unusable blob signed id" do
    expect {
      post admin_media_assets_path, params: {
        media_asset: {
          organization_id: client_org.id,
          content_type: "service",
          file: "not-a-signed-id"
        }
      }
    }.not_to change(MediaAsset, :count)

    expect(response).to redirect_to(admin_media_assets_path)
    expect(flash[:alert]).to include(I18n.t("activerecord.errors.models.media_asset.attributes.file.blank"))
  end

  it "keeps the single-file upload contract when several files arrive in one request" do
    first = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")
    second = fixture_file_upload("spec/fixtures/files/clip.mp4", "video/mp4")

    expect {
      post admin_media_assets_path, params: {
        media_asset: {
          organization_id: client_org.id,
          content_type: "service",
          file: [ first, second ]
        }
      }
    }.to change(MediaAsset, :count).by(1)

    expect(response).to redirect_to(admin_media_asset_path(MediaAsset.last))
  end

  it "assigns organization visibility for own placement" do
    image = fixture_file_upload("spec/fixtures/files/1x1.png", "image/png")

    post admin_media_assets_path, params: {
      media_asset: {
        organization_id: client_org.id,
        content_type: "own",
        file: image
      }
    }

    expect(MediaAsset.last.visibility).to eq("organization")
  end

  it "renders a filter for each column" do
    create(:media_asset, :with_png_file, :ready, organization: client_org)

    get admin_media_assets_path

    expect(response.body).to include('name="q[filename_cont]"')
    expect(response.body).to include('name="q[organization_id_eq]"')
    expect(response.body).to include('name="q[content_kind_eq]"')
    expect(response.body).to include('name="q[content_type_eq]"')
    expect(response.body).to include('name="q[processing_status_eq]"')
    expect(response.body).to include('name="q[content_validated_eq]"')
  end

  describe "column filters" do
    before do
      matching = create(:media_asset, :with_png_file, :ready, :content_validated, organization: client_org)
      matching.file.blob.update!(filename: "gallery-clip.png")
      other_org = create(:organization, name: "Другая организация")
      other = create(:media_asset, :with_mp4_file, organization: other_org, content_type: "commercial")
      other.file.blob.update!(filename: "other-clip.mp4")
    end

    it "filters by filename" do
      get admin_media_assets_path, params: { q: { filename_cont: "GALLERY" } }

      expect(response.body).to include("gallery-clip.png")
      expect(response.body).not_to include("other-clip.mp4")
    end

    it "filters by organization" do
      get admin_media_assets_path, params: { q: { organization_id_eq: client_org.id } }

      expect(response.body).to include("gallery-clip.png")
      expect(response.body).not_to include("other-clip.mp4")
    end

    it "filters by kind, content type, status, and validation" do
      get admin_media_assets_path, params: {
        q: { content_kind_eq: "image", content_type_eq: "own", processing_status_eq: "ready", content_validated_eq: "validated" }
      }

      expect(response.body).to include("gallery-clip.png")
      expect(response.body).not_to include("other-clip.mp4")
    end

    it "filters by content type" do
      get admin_media_assets_path, params: { q: { content_type_eq: "commercial" } }

      expect(response.body).to include("other-clip.mp4")
      expect(response.body).not_to include("gallery-clip.png")
    end

    it "filters unvalidated assets" do
      get admin_media_assets_path, params: { q: { content_validated_eq: "not_validated" } }

      expect(response.body).to include("other-clip.mp4")
      expect(response.body).not_to include("gallery-clip.png")
    end
  end

  it "renders the show page for an asset with attachments" do
    media_asset = create(:media_asset, :with_png_file, :ready, organization: client_org)

    get admin_media_asset_path(media_asset)

    expect(response).to have_http_status(:success)
    expect(response.body).to include("1x1.png")
    expect(response.body).to include("<img")
    expect(response.body).to include(I18n.t("media_assets.content_validation.not_validated"))
    expect(response.body).to include(I18n.t("admin.media_assets.references.empty"))
    expect(response.body).to include(I18n.t("admin.media_assets.destroy_confirm"))
    expect(response.body).not_to include("mark_content_validation")
  end

  it "lists what references the asset, in Russian, with admin links" do
    asset = create(:media_asset, :ready, :content_validated, :with_png_file,
      organization: operator_org, content_type: "service", visibility: "network")
    rotation = create(:rotation, organization: operator_org, name: "Утренняя ротация")
    theme = create(:service_theme, organization: operator_org, name: "Салон")
    order = create(:advertising_order, organization: operator_org, media_asset: asset, product_name: "Реклама витрины")
    station = create(:station, name: "Точка на Ленина")
    playlist = create(:playlist, station: station, for_date: Date.new(2026, 9, 28))
    screen = create(:screen, station: station, name: "Экран у входа")
    play_log = create(:play_log, media_asset: asset, organization: operator_org, screen: screen,
      started_at: Time.zone.parse("2026-09-28 12:00"))
    create(:rotation_item, rotation: rotation, media_asset: asset)
    create(:rotation_item, rotation: theme.welcome_rotation, media_asset: asset)
    create(:rotation_item, rotation: order.rotation, media_asset: asset)
    create(:playlist_item, playlist: playlist, media_asset: asset, position: 1)

    get admin_media_asset_path(asset)

    document = Nokogiri::HTML(response.body)
    hrefs = document.css("a").filter_map { |link| link["href"] }
    expect(response.body).to include(
      I18n.t("admin.media_assets.references.title"),
      I18n.t("admin.media_assets.references.kinds.rotation"),
      I18n.t("enums.broadcast_portrait_block.kind.service_welcome"),
      "Утренняя ротация",
      "Салон",
      "Реклама витрины",
      station.name,
      screen.name
    )
    expect(hrefs).to include(
      admin_rotation_path(rotation),
      admin_service_theme_path(theme),
      admin_advertising_order_path(order),
      admin_station_path(station),
      admin_play_log_path(play_log)
    )
    expect(hrefs).not_to include(admin_rotation_path(order.rotation), admin_rotation_path(theme.welcome_rotation))
    expect(response.body).not_to include(I18n.t("admin.media_assets.references.play_logs_all", count: 1))
  end

  it "deletes the asset, drops referencing rows, and keeps parents" do
    asset = create(:media_asset, :ready, :content_validated, :with_png_file, organization: client_org)
    rotation = create(:rotation, organization: client_org)
    create(:rotation_item, rotation: rotation, media_asset: asset)
    order = create(:advertising_order, organization: client_org, media_asset: asset)
    playlist = create(:playlist, fingerprint: "stale")
    create(:playlist_item, playlist: playlist, media_asset: asset, position: 1)
    sibling = create(:playlist_item, playlist: playlist, position: 2)

    expect {
      delete admin_media_asset_path(asset)
    }.to change(MediaAsset, :count).by(-1)
      .and change { rotation.rotation_items.count }.by(-1)
      .and change { playlist.items.count }.by(-1)
      .and have_enqueued_job(Playlists::GenerateForDateJob).at_least(:once)

    expect(response).to redirect_to(admin_media_assets_path)
    expect(order.reload.media_asset_id).to be_nil
    expect(PlaylistItem.exists?(sibling.id)).to be true
    expect(playlist.reload.fingerprint).to be_nil
    follow_redirect!
    expect(response.body).to include(I18n.t("admin.crud.destroyed"))
  end

  it "renders a mpegts player for a ready video" do
    media_asset = create(:media_asset, :ready, :with_mp4_file, :with_broadcast_ts, organization: client_org)

    get admin_media_asset_path(media_asset)

    expect(response.body).to include('data-controller="media-asset-player"')
    expect(response.body).to include("source.ts")
  end

  it "keeps the preview on a Rails blob path when station signing is configured" do
    media_asset = create(:media_asset, :ready, :with_png_file, organization: client_org)
    stub_blob_service(build_station_s3_service)

    get admin_media_asset_path(media_asset)

    expect(response.body).to include("/rails/active_storage/")
    expect(response.body).not_to include("10.11.0.2")
    expect(response.body).not_to include("s3.mediamodus.ru")
  end

  it "lets an operator traffic manager mark a client asset" do
    sign_in_as(create(:user, :traffic_manager, organization: operator_org))
    media_asset = create(:media_asset, :ready, :with_png_file, organization: client_org)

    post mark_content_validation_admin_media_asset_path(media_asset)

    expect(response).to redirect_to(admin_media_asset_path(media_asset))
    expect(media_asset.reload.content_validated?).to be true
  end

  it "refuses the mark from an operator manager" do
    media_asset = create(:media_asset, :ready, :with_png_file, organization: client_org)

    post mark_content_validation_admin_media_asset_path(media_asset)

    expect(response).to redirect_to(admin_media_asset_path(media_asset))
    expect(flash[:alert]).to eq(I18n.t("media_assets.content_validation.forbidden"))
    expect(media_asset.reload.content_validated?).to be false
  end
end
