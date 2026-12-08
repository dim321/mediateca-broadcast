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

  def station_url(service)
    service.url_for_station(
      "clips/a.mp4",
      expires_in: 24.hours,
      filename: ActiveStorage::Filename.new("a.mp4"),
      content_type: "video/mp4",
      disposition: :inline
    )
  end

  it "signs station URLs for the station host and keeps the client on the private endpoint" do
    service = build_service(
      public_endpoint: "https://s3.mediamodus.ru",
      station_endpoint: "http://10.11.0.2:9000"
    )
    uri = URI.parse(station_url(service))

    expect(uri.scheme).to eq("http")
    expect(uri.host).to eq("10.11.0.2")
    expect(uri.port).to eq(9000)
    expect(uri.path).to eq("/media/clips/a.mp4")
    expect(uri.query).to include("X-Amz-Signature")
    expect(client_endpoint(service)).to include("192.168.88.252:9000")
    expect(client_endpoint(service)).not_to include("10.11.0.2")
  end

  it "keeps browser presigns on the public host when a station endpoint is also set" do
    service = build_service(
      public_endpoint: "https://s3.mediamodus.ru",
      station_endpoint: "http://10.11.0.2:9000"
    )
    upload = service.url_for_direct_upload(
      "clips/a.mp4",
      expires_in: 60,
      content_type: "video/mp4",
      content_length: 12,
      checksum: "checksum"
    )

    expect(URI.parse(service_url(service)).host).to eq("s3.mediamodus.ru")
    expect(URI.parse(upload).host).to eq("s3.mediamodus.ru")
    expect(URI.parse(station_url(service)).host).to eq("10.11.0.2")
  end

  it "returns nil from url_for_station when the station endpoint is omitted" do
    service = build_service(public_endpoint: "https://s3.mediamodus.ru")

    expect(station_url(service)).to be_nil
    expect(URI.parse(service_url(service)).host).to eq("s3.mediamodus.ru")
  end

  it "treats a blank station_endpoint as missing" do
    service = build_service(station_endpoint: "  ")

    expect(station_url(service)).to be_nil
    expect(URI.parse(service_url(service)).host).to eq("192.168.88.252")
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

  it "builds rustfs from storage.yml with a split browser endpoint" do
    with_mediamodus_storage_env do
      service = rustfs_from_storage_yml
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
    end
  end

  it "builds a station presign from storage.yml without moving the client" do
    with_mediamodus_storage_env do
      service = rustfs_from_storage_yml
      uri = URI.parse(station_url(service))

      expect(uri.scheme).to eq("http")
      expect(uri.host).to eq("10.11.0.2")
      expect(uri.port).to eq(9000)
      expect(uri.path).to eq("/media/clips/a.mp4")
      expect(uri.query).to include("X-Amz-Signature")
      expect(client_endpoint(service)).to include("192.168.88.252:9000")
      expect(client_endpoint(service)).not_to include("10.11.0.2")
    end
  end

  def with_mediamodus_storage_env
    keys = %w[
      AWS_ACCESS_KEY_ID
      AWS_SECRET_ACCESS_KEY
      AWS_REGION
      AWS_S3_BUCKET
      AWS_ENDPOINT_URL_S3
      AWS_PUBLIC_ENDPOINT_URL_S3
      AWS_STATION_ENDPOINT_URL_S3
    ]
    originals = keys.index_with { |key| ENV[key] }
    ENV["AWS_ACCESS_KEY_ID"] = "test-access-key"
    ENV["AWS_SECRET_ACCESS_KEY"] = "test-secret-key"
    ENV["AWS_REGION"] = "us-east-1"
    ENV["AWS_S3_BUCKET"] = "media"
    ENV["AWS_ENDPOINT_URL_S3"] = "http://192.168.88.252:9000"
    ENV["AWS_PUBLIC_ENDPOINT_URL_S3"] = "https://s3.mediamodus.ru"
    ENV["AWS_STATION_ENDPOINT_URL_S3"] = "http://10.11.0.2:9000"
    yield
  ensure
    originals.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  def rustfs_from_storage_yml
    configs = YAML.safe_load(ERB.new(Rails.root.join("config/storage.yml").read).result, aliases: true)
    ActiveStorage::Service::Configurator.build(:rustfs, configs)
  end
end
