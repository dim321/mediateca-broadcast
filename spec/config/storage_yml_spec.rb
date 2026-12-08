# frozen_string_literal: true

require "rails_helper"

RSpec.describe "config/storage.yml" do # rubocop:disable RSpec/DescribeClass
  subject(:services) do
    YAML.safe_load(
      ERB.new(Rails.root.join("config/storage.yml").read).result,
      aliases: true
    )
  end

  around do |example|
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
    ENV["AWS_REGION"] = "ru-central-1"
    ENV["AWS_S3_BUCKET"] = "media"
    ENV["AWS_ENDPOINT_URL_S3"] = "http://192.168.1.14:9010"
    ENV.delete("AWS_PUBLIC_ENDPOINT_URL_S3")
    ENV.delete("AWS_STATION_ENDPOINT_URL_S3")
    example.run
  ensure
    originals.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  it "configures rustfs as a private path-style S3 service with SSE-S3" do
    rustfs = services.fetch("rustfs")

    expect(rustfs).to include(
      "service" => "S3",
      "force_path_style" => true,
      "public" => false,
      "region" => "ru-central-1",
      "bucket" => "media",
      "request_checksum_calculation" => "when_required",
      "response_checksum_validation" => "when_required"
    )
    expect(rustfs["endpoint"]).to eq("http://192.168.1.14:9010")
    expect(rustfs).not_to have_key("public_endpoint")
    expect(rustfs).not_to have_key("station_endpoint")
    expect(rustfs.dig("upload", "server_side_encryption")).to eq("AES256")
  end

  it "exposes public_endpoint from AWS_PUBLIC_ENDPOINT_URL_S3 and keeps endpoint" do
    ENV["AWS_ENDPOINT_URL_S3"] = "http://192.168.88.252:9000"
    ENV["AWS_PUBLIC_ENDPOINT_URL_S3"] = "https://s3.mediamodus.ru"

    rustfs = services.fetch("rustfs")

    expect(rustfs["endpoint"]).to eq("http://192.168.88.252:9000")
    expect(rustfs["public_endpoint"]).to eq("https://s3.mediamodus.ru")
    expect(rustfs).not_to have_key("station_endpoint")
    expect(services.fetch("backups")["endpoint"]).to eq("http://192.168.88.252:9000")
    expect(services.fetch("backups")).not_to have_key("public_endpoint")
  end

  it "exposes station_endpoint from AWS_STATION_ENDPOINT_URL_S3 and keeps the job endpoint" do
    ENV["AWS_ENDPOINT_URL_S3"] = "http://192.168.88.252:9000"
    ENV["AWS_STATION_ENDPOINT_URL_S3"] = "http://10.11.0.2:9000"

    rustfs = services.fetch("rustfs")

    expect(rustfs["endpoint"]).to eq("http://192.168.88.252:9000")
    expect(rustfs["station_endpoint"]).to eq("http://10.11.0.2:9000")
    expect(rustfs["force_path_style"]).to be(true)
    expect(rustfs["public"]).to be(false)
    expect(services.fetch("backups")).not_to have_key("station_endpoint")
  end

  it "omits station_endpoint when AWS_STATION_ENDPOINT_URL_S3 is blank" do
    ENV["AWS_STATION_ENDPOINT_URL_S3"] = "  "

    expect(services.fetch("rustfs")).not_to have_key("station_endpoint")
  end

  it "omits public_endpoint when AWS_PUBLIC_ENDPOINT_URL_S3 is blank" do
    ENV["AWS_PUBLIC_ENDPOINT_URL_S3"] = "  "

    expect(services.fetch("rustfs")).not_to have_key("public_endpoint")
    expect(services.fetch("rustfs")["endpoint"]).to eq("http://192.168.1.14:9010")
  end

  it "configures backups as a private path-style S3 service with SSE-S3" do
    backups = services.fetch("backups")

    expect(backups).to include(
      "service" => "S3",
      "force_path_style" => true,
      "public" => false,
      "region" => "ru-central-1",
      "bucket" => "db-backup",
      "endpoint" => "http://192.168.1.14:9010",
      "request_checksum_calculation" => "when_required",
      "response_checksum_validation" => "when_required"
    )
    expect(backups.dig("upload", "server_side_encryption")).to eq("AES256")
  end
end
