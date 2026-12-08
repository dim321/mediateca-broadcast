# frozen_string_literal: true

# Rails 8.1 S3Service forwards every storage.yml key to Aws::S3::Resource.
# `public_endpoint` is not an SDK option, and this Rails version does not
# implement it. Omit it and presigned URLs use `endpoint`. When it is set,
# API calls stay on `endpoint`; only the signature uses the public host.
# The mediamodus proxy forwards that Host unchanged, so a URL signed for the
# LAN address would not verify.
require "active_storage/service/s3_service"

module ActiveStorage
  module S3PublicEndpoint
    def initialize(bucket:, upload: {}, public: false, **options)
      public_endpoint = options.delete(:public_endpoint).presence
      presign_options = presign_client_options(options, public_endpoint)
      super(bucket:, upload:, public:, **options)
      @public_presign_resource = Aws::S3::Resource.new(**presign_options) if presign_options
    end

    def url_for_direct_upload(key, expires_in:, content_type:, content_length:, checksum:, custom_metadata: {})
      return super unless public_presign_resource

      instrument :url, key: key do |payload|
        payload[:url] = presigned_public_url(
          :put,
          key,
          **direct_upload_options(expires_in:, content_type:, content_length:, checksum:, custom_metadata:)
        )
      end
    end

    private

    def private_url(key, expires_in:, filename:, disposition:, content_type:, **client_opts)
      return super unless public_presign_resource

      presigned_public_url(
        :get,
        key,
        expires_in: expires_in.to_i,
        response_content_disposition: content_disposition_with(type: disposition, filename: filename),
        response_content_type: content_type,
        **client_opts
      )
    end

    def public_url(key, **client_opts)
      return super unless public_presign_resource

      public_presign_resource.bucket(bucket.name).object(key).public_url(**client_opts)
    end

    def presign_client_options(options, public_endpoint)
      return if public_endpoint.nil?

      options.merge(endpoint: public_endpoint)
    end

    def direct_upload_options(expires_in:, content_type:, content_length:, checksum:, custom_metadata:)
      {
        expires_in: expires_in.to_i,
        content_type: content_type,
        content_length: content_length,
        content_md5: checksum,
        metadata: custom_metadata,
        whitelist_headers: [ "content-length" ],
        **upload_options
      }
    end

    def presigned_public_url(method, key, **params)
      public_presign_resource.bucket(bucket.name).object(key).presigned_url(method, **params)
    end

    attr_reader :public_presign_resource
  end
end

s3_service = ActiveStorage::Service::S3Service
s3_service.prepend(ActiveStorage::S3PublicEndpoint) unless s3_service.ancestors.include?(ActiveStorage::S3PublicEndpoint)
