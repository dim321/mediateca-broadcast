# frozen_string_literal: true

require "aws-sdk-s3"
require "json"

# Applies config/rustfs/cors-media.json to the private media bucket.
# Does not change bucket policy or ACL.
#
# Path-style requests and checksums only when the API requires them match
# config/storage.yml. Default CRC32 checksums break this RustFS.
module Rustfs
  class PutMediaCors
    class Error < StandardError; end

    RULE_KEYS = {
      "ID" => :id,
      "AllowedOrigins" => :allowed_origins,
      "AllowedMethods" => :allowed_methods,
      "AllowedHeaders" => :allowed_headers,
      "ExposeHeaders" => :expose_headers,
      "MaxAgeSeconds" => :max_age_seconds
    }.freeze

    def self.call(...)
      new(...).call
    end

    def initialize(env: ENV, root: nil, output: $stdout, client: nil)
      @env = env
      @root = root || File.expand_path("../..", __dir__)
      @output = output
      @client = client
    end

    def call
      validate!
      put_cors
      print_applied
    end

    private

    attr_reader :env, :root, :output

    def validate!
      if access_key_id.nil? || secret_access_key.nil?
        raise Error, "set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY"
      end

      raise Error, "set AWS_ENDPOINT_URL_S3 or RUSTFS_ENDPOINT" if endpoint.nil?
      raise Error, "missing #{config_path}" unless File.file?(config_path)
    end

    def put_cors
      client.put_bucket_cors(bucket: bucket, cors_configuration: cors_configuration)
    rescue Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError => error
      raise Error, "put_bucket_cors failed: #{error.message}"
    end

    def print_applied
      applied = client.get_bucket_cors(bucket: bucket)
      output.puts JSON.pretty_generate(document_for(applied))
    rescue Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError => error
      raise Error, "get_bucket_cors failed: #{error.message}"
    end

    def client
      @client ||= Aws::S3::Client.new(
        access_key_id: access_key_id,
        secret_access_key: secret_access_key,
        region: region,
        endpoint: endpoint,
        force_path_style: true,
        request_checksum_calculation: "when_required",
        response_checksum_validation: "when_required"
      )
    end

    def cors_configuration
      document = JSON.parse(File.read(config_path))
      rules = document.fetch("CORSRules")
      raise Error, "CORSRules is missing in #{config_path}" unless rules.is_a?(Array)
      raise Error, "CORSRules is empty in #{config_path}" if rules.empty?

      { cors_rules: rules.map { |rule| map_rule(rule) } }
    rescue JSON::ParserError => error
      raise Error, "#{config_path} is not valid JSON: #{error.message}"
    rescue KeyError
      raise Error, "CORSRules is missing in #{config_path}"
    end

    def map_rule(rule)
      unknown = rule.keys - RULE_KEYS.keys
      raise Error, "unsupported CORS rule keys: #{unknown.join(", ")}" if unknown.any?

      RULE_KEYS.each_with_object({}) do |(json_key, sdk_key), mapped|
        mapped[sdk_key] = rule.fetch(json_key) if rule.key?(json_key)
      end
    end

    def document_for(response)
      {
        "CORSRules" => response.cors_rules.map { |rule| rule_document(rule) }
      }
    end

    def rule_document(rule)
      {
        "ID" => rule.id,
        "AllowedOrigins" => rule.allowed_origins,
        "AllowedMethods" => rule.allowed_methods,
        "AllowedHeaders" => rule.allowed_headers,
        "ExposeHeaders" => rule.expose_headers,
        "MaxAgeSeconds" => rule.max_age_seconds
      }.compact
    end

    def config_path
      File.join(root, "config/rustfs/cors-media.json")
    end

    def access_key_id
      @access_key_id ||= env_value("AWS_ACCESS_KEY_ID")
    end

    def secret_access_key
      @secret_access_key ||= env_value("AWS_SECRET_ACCESS_KEY")
    end

    def endpoint
      @endpoint ||= env_value("RUSTFS_ENDPOINT", "AWS_ENDPOINT_URL_S3")
    end

    def bucket
      @bucket ||= env_value("RUSTFS_BUCKET", "AWS_S3_BUCKET") || "media"
    end

    def region
      @region ||= env_value("AWS_DEFAULT_REGION", "AWS_REGION") || "us-east-1"
    end

    def env_value(*keys)
      keys.each do |key|
        value = env[key].to_s.strip
        return value unless value.empty?
      end
      nil
    end
  end
end
