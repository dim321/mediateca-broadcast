# frozen_string_literal: true

require "rails_helper"
require "aws-sdk-s3"
require "tmpdir"

RSpec.describe Rustfs::PutMediaCors do
  let(:output) { StringIO.new }
  let(:env) do
    {
      "AWS_ACCESS_KEY_ID" => "test-access-key",
      "AWS_SECRET_ACCESS_KEY" => "test-secret-key",
      "AWS_ENDPOINT_URL_S3" => "http://192.168.88.252:9000",
      "AWS_REGION" => "us-east-1",
      "AWS_S3_BUCKET" => "media"
    }
  end
  let(:client) { instance_double(Aws::S3::Client) }
  let(:applied_rule) do
    instance_double(
      Aws::S3::Types::CORSRule,
      id: "cabinet-mediamodus",
      allowed_origins: [ "https://mediamodus.ru" ],
      allowed_methods: [ "GET", "PUT", "HEAD" ],
      allowed_headers: [ "Content-Type" ],
      expose_headers: [ "ETag" ],
      max_age_seconds: 3600
    )
  end
  let(:applied) { instance_double(Aws::S3::Types::GetBucketCorsOutput, cors_rules: [ applied_rule ]) }

  def apply(client: nil, root: nil)
    kwargs = { env: env, output: output }
    kwargs[:client] = client unless client.nil?
    kwargs[:root] = root unless root.nil?
    described_class.call(**kwargs)
  end

  def expected_configuration
    document = JSON.parse(Rails.root.join("config/rustfs/cors-media.json").read)
    {
      cors_rules: document.fetch("CORSRules").map { |rule| expected_rule(rule) }
    }
  end

  def expect_path_style_client(endpoint:, region:)
    expect(Aws::S3::Client).to have_received(:new).with(
      access_key_id: "test-access-key",
      secret_access_key: "test-secret-key",
      region: region,
      endpoint: endpoint,
      force_path_style: true,
      request_checksum_calculation: "when_required",
      response_checksum_validation: "when_required"
    )
  end

  def expect_put(s3, bucket:)
    expect(s3).to have_received(:put_bucket_cors).with(
      bucket: bucket,
      cors_configuration: expected_configuration
    )
  end

  def expected_rule(rule)
    {
      id: rule.fetch("ID"),
      allowed_origins: rule.fetch("AllowedOrigins"),
      allowed_methods: rule.fetch("AllowedMethods"),
      allowed_headers: rule.fetch("AllowedHeaders"),
      expose_headers: rule.fetch("ExposeHeaders"),
      max_age_seconds: rule.fetch("MaxAgeSeconds")
    }
  end

  describe "app container env" do
    let(:built) { instance_double(Aws::S3::Client) }

    before do
      allow(Aws::S3::Client).to receive(:new).and_return(built)
      allow(built).to receive_messages(put_bucket_cors: nil, get_bucket_cors: applied)
    end

    it "puts the committed CORS document with a path-style client" do
      apply

      expect_path_style_client(endpoint: "http://192.168.88.252:9000", region: "us-east-1")
      expect_put(built, bucket: "media")
    end

    it "prints the CORS read back from the bucket" do
      apply

      printed = JSON.parse(output.string)
      expect(printed.dig("CORSRules", 0, "AllowedOrigins")).to eq([ "https://mediamodus.ru" ])
      expect(printed.dig("CORSRules", 0, "AllowedMethods")).to eq([ "GET", "PUT", "HEAD" ])
      expect(printed.dig("CORSRules", 0, "ID")).to eq("cabinet-mediamodus")
    end
  end

  describe "with script overrides" do
    let(:built) { instance_double(Aws::S3::Client) }

    before do
      env["RUSTFS_ENDPOINT"] = "http://10.11.0.2:9000"
      env["RUSTFS_BUCKET"] = "clips"
      env["AWS_DEFAULT_REGION"] = "eu-central-1"
      allow(Aws::S3::Client).to receive(:new).and_return(built)
      allow(built).to receive_messages(put_bucket_cors: nil, get_bucket_cors: applied)
    end

    it "prefers RUSTFS_ENDPOINT, RUSTFS_BUCKET, and AWS_DEFAULT_REGION" do
      apply

      expect_path_style_client(endpoint: "http://10.11.0.2:9000", region: "eu-central-1")
      expect_put(built, bucket: "clips")
    end
  end

  describe "when region and bucket env are absent" do
    let(:built) { instance_double(Aws::S3::Client) }

    before do
      env.delete("AWS_REGION")
      env.delete("AWS_S3_BUCKET")
      allow(Aws::S3::Client).to receive(:new).and_return(built)
      allow(built).to receive_messages(put_bucket_cors: nil, get_bucket_cors: applied)
    end

    it "defaults the region to us-east-1 and the bucket to media" do
      apply

      expect_path_style_client(endpoint: "http://192.168.88.252:9000", region: "us-east-1")
      expect_put(built, bucket: "media")
    end
  end

  describe "when credentials are missing" do
    before do
      allow(Aws::S3::Client).to receive(:new)
    end

    it "fails when the access key is blank" do
      env["AWS_ACCESS_KEY_ID"] = " "

      expect { apply }.to raise_error(
        described_class::Error,
        "set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY"
      )
      expect(Aws::S3::Client).not_to have_received(:new)
    end

    it "fails when the secret key is missing" do
      env.delete("AWS_SECRET_ACCESS_KEY")

      expect { apply }.to raise_error(
        described_class::Error,
        "set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY"
      )
      expect(Aws::S3::Client).not_to have_received(:new)
    end
  end

  describe "when the endpoint is missing" do
    before do
      allow(Aws::S3::Client).to receive(:new)
    end

    it "names the endpoint variables and does not call S3" do
      env["AWS_ENDPOINT_URL_S3"] = " "

      expect { apply }.to raise_error(
        described_class::Error,
        "set AWS_ENDPOINT_URL_S3 or RUSTFS_ENDPOINT"
      )
      expect(Aws::S3::Client).not_to have_received(:new)
    end
  end

  it "fails when the CORS document is not in the application root" do
    Dir.mktmpdir do |dir|
      expect { apply(root: dir) }.to raise_error(
        described_class::Error,
        "missing #{File.join(dir, "config/rustfs/cors-media.json")}"
      )
    end
  end

  it "reports a failed put" do
    allow(client).to receive(:put_bucket_cors).and_raise(
      Aws::S3::Errors::ServiceError.new(nil, "no such bucket")
    )

    expect { apply(client: client) }.to raise_error(
      described_class::Error,
      "put_bucket_cors failed: no such bucket"
    )
  end

  it "reports a failed read after the put" do
    allow(client).to receive(:put_bucket_cors)
    allow(client).to receive(:get_bucket_cors).and_raise(
      Aws::S3::Errors::ServiceError.new(nil, "access denied")
    )

    expect { apply(client: client) }.to raise_error(
      described_class::Error,
      "get_bucket_cors failed: access denied"
    )
  end
end
