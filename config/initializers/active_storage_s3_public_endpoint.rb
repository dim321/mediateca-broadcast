# frozen_string_literal: true

# Rails 8.1 S3Service forwards every storage.yml key to Aws::S3::Resource.
# `public_endpoint` and `station_endpoint` are not SDK options, and this Rails
# version does not implement them. API calls stay on `endpoint`.
# Browser signatures use `public_endpoint`. Station package GETs use
# `station_endpoint` only through `url_for_station`. A signature for one host
# does not verify on the other. Omit either and that presign is unavailable
# (`url_for_station` returns nil; browser URLs then use `endpoint`).
# The mediamodus proxy forwards the browser Host unchanged, so a URL signed
# for the LAN address would not verify there either.
require "active_storage/service/s3_service"

module ActiveStorage
  module S3PublicEndpoint
    def initialize(bucket:, upload: {}, public: false, **options)
      public_endpoint = options.delete(:public_endpoint).presence
      station_endpoint = options.delete(:station_endpoint).presence
      presign_options = presign_client_options(options, public_endpoint)
      station_options = presign_client_options(options, station_endpoint)
      super(bucket:, upload:, public:, **options)
      @public_presign_resource = Aws::S3::Resource.new(**presign_options) if presign_options
      @station_presign_resource = Aws::S3::Resource.new(**station_options) if station_options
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

    def url_for_station(key, expires_in:, filename:, content_type:, disposition:, time: nil)
      return unless station_presign_resource

      params = {
        expires_in: expires_in.to_i,
        response_content_disposition: content_disposition_with(type: disposition, filename: filename),
        response_content_type: content_type
      }
      params[:time] = time if time

      instrument :url, key: key do |payload|
        payload[:url] = station_presign_resource.bucket(bucket.name).object(key).presigned_url(:get, **params)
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

    def presign_client_options(options, presign_endpoint)
      return if presign_endpoint.nil?

      options.merge(endpoint: presign_endpoint)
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

    attr_reader :public_presign_resource, :station_presign_resource
  end
end

s3_service = ActiveStorage::Service::S3Service
s3_service.prepend(ActiveStorage::S3PublicEndpoint) unless s3_service.ancestors.include?(ActiveStorage::S3PublicEndpoint)
