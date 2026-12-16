# frozen_string_literal: true

module Admin
  class MediaAssetsController < Admin::BaseController
    NETWORK_CONTENT_TYPES = %w[service neutral].freeze

    def index
      @q = MediaAsset.ransack(ransack_params)
      @q.sorts = "created_at desc" if @q.sorts.empty?
      @media_assets = @q.result.includes(:organization).with_attached_file.page(params[:page]).per(25)
      @organizations = Organization.order(:name)
    end

    def show
      @media_asset = MediaAsset.with_attached_file.with_attached_preview.with_attached_broadcast_file
        .includes(:content_validated_by).find(params[:id])
      @references = MediaAssets::References.call(media_asset: @media_asset)
    end

    def create
      @media_asset = MediaAsset.new(media_asset_create_params)
      @media_asset.uploaded_by = Current.user
      @media_asset.visibility = default_visibility_for(@media_asset.content_type)
      attach_upload_file

      if @media_asset.save
        respond_created
      else
        respond_create_failed
      end
    rescue StandardError => e
      raise unless @media_asset&.persisted? && Media::StorageErrors.network?(e)

      ProcessMediaMetadataJob.perform_later(@media_asset.id)
      respond_created
    end

    def mark_content_validation
      media_asset = MediaAsset.find(params[:id])
      unless Current.user.traffic_manager?
        redirect_to admin_media_asset_path(media_asset),
          alert: t("media_assets.content_validation.forbidden"), status: :see_other
        return
      end

      MediaAssets::MarkContentValidated.call(media_asset: media_asset, user: Current.user)
      redirect_to admin_media_asset_path(media_asset),
        notice: t("media_assets.content_validation.marked"), status: :see_other
    rescue MediaAssets::Error => e
      redirect_to admin_media_asset_path(media_asset), alert: e.message, status: :see_other
    end

    def revoke_content_validation
      media_asset = MediaAsset.find(params[:id])
      unless Current.user.traffic_manager?
        redirect_to admin_media_asset_path(media_asset),
          alert: t("media_assets.content_validation.forbidden"), status: :see_other
        return
      end

      MediaAssets::RevokeContentValidation.call(media_asset: media_asset)
      redirect_to admin_media_asset_path(media_asset),
        notice: t("media_assets.content_validation.revoked"), status: :see_other
    end

    def edit
      @media_asset = MediaAsset.find(params[:id])
    end

    def update
      @media_asset = MediaAsset.find(params[:id])
      if @media_asset.update(media_asset_params)
        redirect_to admin_media_asset_path(@media_asset), notice: t("admin.crud.updated"), status: :see_other
      else
        render :edit, status: :unprocessable_content
      end
    end

    def destroy
      @media_asset = MediaAsset.find(params[:id])
      destroy_with_restriction(@media_asset, admin_media_assets_path, notice: t("admin.crud.destroyed"))
    end

    private

    # The batch uploader asks for a turbo stream and prepends the new row.
    # A normal form post still redirects to the asset.
    def respond_created
      @listed_media_asset_count = listed_media_asset_count
      respond_to do |format|
        format.html do
          redirect_to admin_media_asset_path(@media_asset), notice: t("admin.media_assets.uploaded"),
            status: :see_other
        end
        format.turbo_stream
      end
    end

    def respond_create_failed
      respond_to do |format|
        format.html do
          redirect_to admin_media_assets_path, alert: @media_asset.errors.full_messages.to_sentence,
            status: :see_other
        end
        format.turbo_stream { head :unprocessable_content }
      end
    end

    def media_asset_params
      params.expect(
        media_asset: [
          :organization_id,
          :uploaded_by_id,
          :content_kind,
          :content_type,
          :visibility,
          :processing_status,
          :duration_seconds
        ]
      )
    end

    def media_asset_create_params
      # permit keeps array `file` out of expect's strict shape; upload_file reads it.
      params.require(:media_asset).permit(:organization_id, :content_type, :orientation, :strip_audio)
    end

    def upload_file
      file = params.dig(:media_asset, :file)
      file.is_a?(Array) ? file.first : file
    end

    # Multipart sends an uploaded file. Direct upload sends the blob signed id
    # after the browser PUT the bytes to storage.
    def attach_upload_file
      file = upload_file
      return if file.blank?

      @media_asset.file.attach(file)
    rescue ActiveSupport::MessageVerifier::InvalidSignature,
           ActiveRecord::RecordNotFound,
           ActiveStorage::FileNotFoundError
      Rails.logger.info("Rejected admin media asset upload with an unusable blob signed id")
    end

    def default_visibility_for(content_type)
      NETWORK_CONTENT_TYPES.include?(content_type.to_s) ? :network : :organization
    end

    # The batch posts from the index the operator is looking at, filters included.
    def listed_media_asset_count
      MediaAsset.ransack(list_ransack_params).result.count
    end

    def list_ransack_params
      parsed = Rack::Utils.parse_nested_query(URI.parse(request.referer.to_s).query.to_s)
      raw = parsed["q"]
      raw.is_a?(Hash) ? raw : {}
    rescue URI::InvalidURIError, ArgumentError
      {}
    end
  end
end
