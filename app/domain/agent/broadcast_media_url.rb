# frozen_string_literal: true

module Agent
  # Absolute presigned GET for a station cache. Cabinet and admin preview stay
  # on the Rails proxy. The signature is for `station_endpoint`
  # (`AWS_STATION_ENDPOINT_URL_S3`), not the browser host.
  #
  # Expiry follows the package window (`Station#offline_cache_hours`, the same
  # span as `valid_until`) and is never shorter than 24 hours. SigV4 allows at
  # most 7 days. A 24-hour bucket keeps the query string stable inside that
  # window: `X-Amz-Date` is the bucket start and `X-Amz-Expires` is the horizon
  # plus one bucket, so at least the horizon is still left when the bucket
  # rolls. Without that, every poll would change `media.url`, the package etag,
  # and the station `.url` sidecar.
  class BroadcastMediaUrl < BaseService
    DEFAULT_EXPIRES_IN = 24.hours
    STABILITY_BUCKET = 24.hours
    MAX_EXPIRES_IN = 7.days

    def self.signing_bucket(now = Time.current)
      Time.zone.at((now.to_i / STABILITY_BUCKET.to_i) * STABILITY_BUCKET.to_i).utc
    end

    def initialize(attachment, station:)
      @attachment = attachment
      @station = station
    end

    def call
      station_url || proxy_path
    end

    private

    attr_reader :attachment, :station

    def station_url
      blob = attachment.blob
      service = blob.service
      return unless service.respond_to?(:url_for_station)

      service.url_for_station(
        blob.key,
        expires_in: expires_in,
        filename: blob.filename,
        content_type: blob.content_type,
        disposition: :inline,
        time: signing_anchor
      )
    end

    def expires_in
      horizon = station.offline_cache_hours.to_i.hours
      ttl = [ DEFAULT_EXPIRES_IN, horizon ].max
      [ ttl + STABILITY_BUCKET, MAX_EXPIRES_IN ].min
    end

    def signing_anchor
      self.class.signing_bucket
    end

    def proxy_path
      Rails.application.routes.url_helpers.rails_blob_path(
        attachment,
        disposition: "inline",
        only_path: true
      )
    end
  end
end
