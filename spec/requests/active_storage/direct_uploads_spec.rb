# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Active Storage direct uploads", type: :request do
  let(:blob_params) do
    {
      filename: "clip.mp4",
      byte_size: 12,
      checksum: Digest::MD5.base64digest("clip.mp4"),
      content_type: "video/mp4"
    }
  end

  def post_blob(params = blob_params)
    post rails_direct_uploads_path, params: { blob: params }, as: :json
  end

  it "rejects guests" do
    expect { post_blob }.not_to change(ActiveStorage::Blob, :count)

    expect(response).to have_http_status(:unauthorized)
  end

  it "rejects accountants" do
    sign_in_as(create(:user, :accountant))

    expect { post_blob }.not_to change(ActiveStorage::Blob, :count)
    expect(response).to have_http_status(:unauthorized)
  end

  it "presigns an allowed file for an operator" do
    sign_in_as(create(:user, :manager, organization: create(:organization, :operator)))

    expect { post_blob }.to change(ActiveStorage::Blob, :count).by(1)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["signed_id"]).to eq(ActiveStorage::Blob.last.signed_id)
  end

  it "presigns an allowed file at the size limit" do
    sign_in_as(create(:user))

    expect { post_blob(blob_params.merge(byte_size: MediaAsset::MAX_FILE_SIZE)) }
      .to change(ActiveStorage::Blob, :count).by(1)

    body = response.parsed_body
    expect(response).to have_http_status(:ok)
    expect(body["signed_id"]).to eq(ActiveStorage::Blob.last.signed_id)
    expect(body.dig("direct_upload", "url")).to be_present
    expect(body.dig("direct_upload", "headers", "Content-Type")).to eq("video/mp4")
  end

  it "does not presign a file over the media asset limit" do
    sign_in_as(create(:user))

    expect { post_blob(blob_params.merge(byte_size: MediaAsset::MAX_FILE_SIZE + 1)) }
      .not_to change(ActiveStorage::Blob, :count)

    expect(response).to have_http_status(:unprocessable_content)
  end

  it "presigns a QuickTime MOV" do
    sign_in_as(create(:user))

    expect { post_blob(blob_params.merge(filename: "clip.mov", content_type: "video/quicktime")) }
      .to change(ActiveStorage::Blob, :count).by(1)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("direct_upload", "headers", "Content-Type")).to eq("video/quicktime")
  end

  it "does not presign an unsupported content type" do
    sign_in_as(create(:user))

    expect { post_blob(blob_params.merge(filename: "notes.txt", content_type: "text/plain")) }
      .not_to change(ActiveStorage::Blob, :count)

    expect(response).to have_http_status(:unprocessable_content)
  end
end
