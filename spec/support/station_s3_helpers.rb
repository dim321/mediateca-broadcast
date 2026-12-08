# frozen_string_literal: true

module StationS3Helpers
  def build_station_s3_service(station_endpoint: "http://10.11.0.2:9000", public_endpoint: "https://s3.mediamodus.ru")
    extra = {}
    extra[:station_endpoint] = station_endpoint unless station_endpoint.nil?
    extra[:public_endpoint] = public_endpoint unless public_endpoint.nil?

    ActiveStorage::Service::S3Service.new(
      access_key_id: "test-access-key",
      secret_access_key: "test-secret-key",
      region: "us-east-1",
      bucket: "media",
      endpoint: "http://192.168.88.252:9000",
      force_path_style: true,
      **extra
    )
  end

  def stub_blob_service(service)
    allow_any_instance_of(ActiveStorage::Blob).to receive(:service).and_return(service)
  end

  def amz_expires(url)
    params = URI.decode_www_form(URI(url).query).to_h
    value = params["X-Amz-Expires"] || params["x-amz-expires"]
    value.to_i
  end
end
