# frozen_string_literal: true

require "rails_helper"

RSpec.describe ActiveStorage::Service::S3Service do
  def build_service(**extra)
    described_class.new(
      access_key_id: "test-access-key",
      secret_access_key: "test-secret-key",
      region: "us-east-1",
      bucket: "media",
      endpoint: "http://192.168.88.252:9000",
      force_path_style: true,
      **extra
    )
  end

  def service_url(service)
    service.url(
      "clips/a.mp4",
      expires_in: 60,
      filename: ActiveStorage::Filename.new("a.mp4"),
      content_type: "video/mp4",
      disposition: :inline
    )
  end

  def client_endpoint(service)
    service.client.client.config.endpoint.to_s
  end

  it "signs browser URLs for the public host and keeps the client on the private endpoint" do
    service = build_service(public_endpoint: "https://s3.mediamodus.ru")
    uri = URI.parse(service_url(service))

    expect(uri.scheme).to eq("https")
    expect(uri.host).to eq("s3.mediamodus.ru")
    expect(uri.path).to start_with("/media/")
    expect(uri.query).to include("X-Amz-Signature")
    expect(client_endpoint(service)).to include("192.168.88.252:9000")
    expect(client_endpoint(service)).not_to include("s3.mediamodus.ru")
  end

  it "signs direct-upload URLs for the public host without moving the client" do
    service = build_service(public_endpoint: "https://s3.mediamodus.ru")
    url = service.url_for_direct_upload(
      "clips/a.mp4",
      expires_in: 60,
      content_type: "video/mp4",
      content_length: 12,
      checksum: "checksum"
    )

    expect(URI.parse(url).host).to eq("s3.mediamodus.ru")
    expect(client_endpoint(service)).to include("192.168.88.252:9000")
  end

  it "signs with the private endpoint when public_endpoint is omitted" do
    service = build_service
    uri = URI.parse(service_url(service))

    expect(uri.scheme).to eq("http")
    expect(uri.host).to eq("192.168.88.252")
    expect(uri.port).to eq(9000)
    expect(client_endpoint(service)).to include("192.168.88.252:9000")
  end

  it "treats a blank public_endpoint as missing" do
    service = build_service(public_endpoint: "  ")
    uri = URI.parse(service_url(service))

    expect(uri.host).to eq("192.168.88.252")
    expect(uri.port).to eq(9000)
  end

  it "builds rustfs from storage.yml with a split endpoint" do
    keys = %w[
      AWS_ACCESS_KEY_ID
      AWS_SECRET_ACCESS_KEY
      AWS_REGION
      AWS_S3_BUCKET
      AWS_ENDPOINT_URL_S3
      AWS_PUBLIC_ENDPOINT_URL_S3
    ]
    originals = keys.index_with { |key| ENV[key] }
    ENV["AWS_ACCESS_KEY_ID"] = "test-access-key"
    ENV["AWS_SECRET_ACCESS_KEY"] = "test-secret-key"
    ENV["AWS_REGION"] = "us-east-1"
    ENV["AWS_S3_BUCKET"] = "media"
    ENV["AWS_ENDPOINT_URL_S3"] = "http://192.168.88.252:9000"
    ENV["AWS_PUBLIC_ENDPOINT_URL_S3"] = "https://s3.mediamodus.ru"

    configs = YAML.safe_load(ERB.new(Rails.root.join("config/storage.yml").read).result, aliases: true)
    service = ActiveStorage::Service::Configurator.build(:rustfs, configs)
    uri = URI.parse(service_url(service))

    direct_uri = URI.parse(service.url_for_direct_upload(
      "clips/a.mp4",
      expires_in: 60,
      content_type: "video/mp4",
      content_length: 12,
      checksum: "checksum"
    ))

    expect(uri.host).to eq("s3.mediamodus.ru")
    expect(uri.path).to start_with("/media/")
    expect(direct_uri.host).to eq("s3.mediamodus.ru")
    expect(direct_uri.query.downcase).to include("x-amz-server-side-encryption=aes256")
    expect(client_endpoint(service)).to include("192.168.88.252:9000")
  ensure
    originals.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end
end
