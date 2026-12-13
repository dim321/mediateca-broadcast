# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::Agent::Uploads", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  after { travel_back }

  let(:png_bytes) { Rails.root.join("spec/fixtures/files/1x1.png").binread }
  let(:mp4_bytes) { Rails.root.join("spec/fixtures/files/clip.mp4").binread }
  let(:command) { create(:agent_command, command_type: "screenshot", params: {}) }

  before do
    allow_any_instance_of(AgentCommand).to receive(:broadcast_admin_screenshot_preview)
  end

  def put_artifact(token:, body:, content_type:)
    put "/api/agent/uploads/#{token}",
      params: body,
      headers: { "CONTENT_TYPE" => content_type }
  end

  it "stores a png without a bearer token" do
    token = Agent::ArtifactToken.generate(command.public_id)

    put_artifact(token:, body: png_bytes, content_type: "image/png")

    expect(response).to have_http_status(:no_content)
    expect(command.reload.artifact.download.b).to eq(png_bytes.b)
    expect(command.artifact.download.b).to start_with(Agent::StoreArtifact::PNG_MAGIC)
    expect(command.artifact.content_type).to eq("image/png")
    expect(command.artifact.filename.to_s).to eq("screenshot.png")
  end

  it "broadcasts the admin screenshot preview after a successful upload" do
    token = Agent::ArtifactToken.generate(command.public_id)
    allow_any_instance_of(AgentCommand).to receive(:broadcast_admin_screenshot_preview).and_call_original
    expect_any_instance_of(AgentCommand).to receive(:broadcast_replace_to).with(
      [ command.screen, :screenshot ],
      hash_including(
        target: ActionView::RecordIdentifier.dom_id(command.screen, :screenshot_preview),
        partial: "admin/screens/screenshot_preview"
      )
    )

    put_artifact(token:, body: png_bytes, content_type: "image/png")

    expect(response).to have_http_status(:no_content)
  end

  it "replaces the blob when the station retries the put" do
    token = Agent::ArtifactToken.generate(command.public_id)
    other_png = png_bytes.dup
    # Flip a non-magic IHDR byte so the second body differs but stays a PNG prefix.
    other_png.setbyte(other_png.bytesize - 1, other_png.getbyte(other_png.bytesize - 1) ^ 0x01)

    put_artifact(token:, body: png_bytes, content_type: "image/png")
    put_artifact(token:, body: other_png, content_type: "image/png")

    expect(response).to have_http_status(:no_content)
    expect(command.reload.artifact.download.b).to eq(other_png.b)
  end

  it "returns 403 for a bad token and does not use 401" do
    put_artifact(token: "not-a-token", body: png_bytes, content_type: "image/png")

    expect(response).to have_http_status(:forbidden)
    expect(response).not_to have_http_status(:unauthorized)
  end

  it "returns 403 for an expired token and does not use 401" do
    token = Agent::ArtifactToken.generate(command.public_id)
    travel 16.minutes

    put_artifact(token:, body: png_bytes, content_type: "image/png")

    expect(response).to have_http_status(:forbidden)
    expect(response).not_to have_http_status(:unauthorized)
    expect(command.reload.artifact).not_to be_attached
  end

  it "returns 413 when the body exceeds the size limit" do
    stub_const("Agent::StoreArtifact::MAX_BYTES", 4)
    token = Agent::ArtifactToken.generate(command.public_id)

    put_artifact(token:, body: png_bytes, content_type: "image/png")

    expect(response).to have_http_status(:content_too_large)
    expect(command.reload.artifact).not_to be_attached
  end

  it "returns 415 when the content type does not match the command" do
    token = Agent::ArtifactToken.generate(command.public_id)

    put_artifact(token:, body: png_bytes, content_type: "text/plain")

    expect(response).to have_http_status(:unsupported_media_type)
    expect(command.reload.artifact).not_to be_attached
  end

  it "returns 422 for an empty body" do
    token = Agent::ArtifactToken.generate(command.public_id)

    put_artifact(token:, body: "", content_type: "image/png")

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body).to eq("error" => "empty_body")
  end

  it "returns 422 when the body is HTML instead of a PNG" do
    token = Agent::ArtifactToken.generate(command.public_id)

    put_artifact(token:, body: "<!DOCTYPE html><html></html>", content_type: "image/png")

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body).to eq("error" => "invalid_payload")
    expect(command.reload.artifact).not_to be_attached
  end

  it "stores an mp4 for a record command" do
    record = create(:agent_command, command_type: "record", params: { "seconds" => 15 })
    token = Agent::ArtifactToken.generate(record.public_id)

    put_artifact(token:, body: mp4_bytes, content_type: "video/mp4")

    expect(response).to have_http_status(:no_content)
    expect(record.reload.artifact.download.b).to eq(mp4_bytes.b)
    expect(record.artifact.filename.to_s).to eq("record.mp4")
    expect(record.artifact.content_type).to eq("video/mp4")
  end

  it "serves the uploaded png via rails blob as a downloadable image/png" do
    token = Agent::ArtifactToken.generate(command.public_id)
    put_artifact(token:, body: png_bytes, content_type: "image/png")
    expect(response).to have_http_status(:no_content)

    get rails_blob_path(command.reload.artifact, disposition: :attachment)

    expect(response).to have_http_status(:redirect).or have_http_status(:ok)
    follow_redirect! if response.redirect?

    expect(response.media_type).to eq("image/png")
    expect(response.body.b).to start_with(Agent::StoreArtifact::PNG_MAGIC)
    expect(response.body.b).to eq(png_bytes.b)
  end
end
