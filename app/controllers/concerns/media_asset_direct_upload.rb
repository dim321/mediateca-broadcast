# frozen_string_literal: true

# Cabinet clips, admin service-theme clips, and the admin media library
# request presigned PUTs here.
# Callers who cannot create a media asset, and files the library would reject,
# do not get one.
module MediaAssetDirectUpload
  extend ActiveSupport::Concern

  prepended do
    before_action :authorize_media_asset_direct_upload
  end

  def create
    return head :unprocessable_content unless acceptable_media_blob?

    super
  end

  private

  def authorize_media_asset_direct_upload
    user = User.find_by(id: session[:user_id]) if session[:user_id].present?
    return if MediaAssetPolicy.new(user, MediaAsset.new).create?

    head :unauthorized
  end

  def acceptable_media_blob?
    args = blob_args
    byte_size = Integer(args[:byte_size])
    return false if byte_size.negative? || byte_size > MediaAsset::MAX_FILE_SIZE

    MediaAsset::ALLOWED_CONTENT_TYPES.key?(args[:content_type].to_s)
  rescue ArgumentError, TypeError
    false
  end
end
