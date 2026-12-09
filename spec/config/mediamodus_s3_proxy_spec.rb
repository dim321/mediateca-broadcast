# frozen_string_literal: true

require "rails_helper"

RSpec.describe "mediamodus public S3 proxy" do # rubocop:disable RSpec/DescribeClass
  let(:deploy_text) { Rails.root.join("config/deploy.mediamodus.yml").read }
  let(:deploy) { YAML.safe_load(deploy_text) }
  let(:nginx_text) { Rails.root.join("config/s3-proxy/nginx.conf").read }
  let(:cors) { JSON.parse(Rails.root.join("config/rustfs/cors-media.json").read) }
  let(:cors_script) { Rails.root.join("bin/rustfs-put-media-cors").read }
  let(:cors_apply) { Rails.root.join("lib/rustfs/put_media_cors.rb").read }
  let(:rule) { cors.fetch("CORSRules").fetch(0) }

  it "signs station package URLs only from the mediamodus destination" do
    expect(deploy.dig("env", "clear", "AWS_STATION_ENDPOINT_URL_S3")).to eq("http://10.11.0.2:9000")
    expect(deploy.dig("env", "clear", "AWS_ENDPOINT_URL_S3")).to eq("http://192.168.88.252:9000")
    expect(deploy.dig("env", "clear", "AWS_PUBLIC_ENDPOINT_URL_S3")).to eq("https://s3.mediamodus.ru")
    expect(Rails.root.join("config/deploy.yml").read).not_to include("AWS_STATION_ENDPOINT_URL_S3")
  end

  it "keeps the Rails host on mediamodus.ru and the Hub S3 endpoint on the LAN" do
    expect(deploy.dig("proxy", "host")).to eq("mediamodus.ru")
    expect(deploy.dig("proxy", "ssl")).to be(true)
    expect(deploy.dig("env", "clear", "AWS_ENDPOINT_URL_S3")).to eq("http://192.168.88.252:9000")
    expect(deploy.dig("proxy", "host")).not_to include("s3.mediamodus.ru")
  end

  it "publishes s3.mediamodus.ru only on the s3-proxy accessory" do
    accessory = deploy.dig("accessories", "s3-proxy")

    expect(accessory.dig("proxy", "host")).to eq("s3.mediamodus.ru")
    expect(accessory.dig("proxy", "ssl")).to be(true)
    expect(accessory.dig("proxy", "app_port")).to eq(80)
    expect(accessory.dig("proxy", "healthcheck", "path")).to eq("/kamal-health")
    expect(accessory.dig("proxy", "response_timeout")).to eq(3600)
    expect(accessory.dig("proxy", "buffering", "requests")).to be(false)
    expect(accessory.dig("proxy", "buffering", "responses")).to be(false)
    expect(accessory).not_to have_key("port")
  end

  it "reverse-proxies to the LAN RustFS and forwards the original host and URI" do
    expect(nginx_text).to include("proxy_pass http://192.168.88.252:9000;")
    expect(nginx_text).to include("merge_slashes off;")
    expect(nginx_text).to include("proxy_set_header Host $http_host;")
    expect(nginx_text).to include("server_name s3.mediamodus.ru;")
    expect(nginx_text).to include("location = /kamal-health")
    expect(nginx_text).not_to include("server_name mediamodus.ru;")
    expect(nginx_text).not_to include("Access-Control-Allow-Origin")
  end

  it "documents station HTTP on 9000/tcp from the station VPN" do
    expect(deploy_text).to include("9000/tcp")
    expect(deploy_text).to include("10.20.0.0/22")
    expect(deploy_text).to include("http://10.11.0.2:9000")
  end

  it "lowers web HTTP_READ_TIMEOUT after clip bodies leave the Hub path" do
    expect(deploy.dig("env", "clear", "HTTP_READ_TIMEOUT")).to eq(180)
    expect(deploy.dig("env", "clear", "HTTP_WRITE_TIMEOUT")).to eq(300)
    expect(Rails.root.join("config/deploy.yml").read).to include("HTTP_READ_TIMEOUT: 300")
  end

  it "allows cabinet browser CORS on the private media bucket only" do
    expect(cors.fetch("CORSRules").size).to eq(1)
    expect(rule.fetch("AllowedOrigins")).to eq([ "https://mediamodus.ru" ])
    expect(rule.fetch("AllowedMethods")).to eq([ "GET", "PUT", "HEAD" ])
    expect(rule.fetch("AllowedHeaders")).to include("Content-Type", "Content-MD5", "Content-Disposition", "x-amz-*")
    expect(rule.fetch("ExposeHeaders")).to include("ETag")
  end

  it "applies bucket CORS from the app container and leaves the bucket private" do
    expect(cors_script).to include("PutMediaCors")
    expect(cors_script).not_to include("docker")
    expect(cors_apply).to include("put_bucket_cors")
    expect(cors_apply).to include("force_path_style: true")
    expect(cors_apply).not_to include("put_bucket_policy")
    expect(cors_apply).not_to include("put-bucket-policy")
    expect(cors_apply).not_to include("public-read")
    expect(cors_apply).not_to include("docker")
  end
end
