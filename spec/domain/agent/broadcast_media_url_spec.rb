# frozen_string_literal: true

require "rails_helper"

RSpec.describe Agent::BroadcastMediaUrl do
  include StationS3Helpers
  include ActiveSupport::Testing::TimeHelpers

  def attachment_for(station_hours: 24)
    station = create(:station, offline_cache_hours: station_hours)
    asset = create(:media_asset, :ready, :with_png_file)
    [ station, asset.broadcast_delivery_attachment ]
  end

  it "signs an absolute path-style GET on the station endpoint" do
    station, attachment = attachment_for
    stub_blob_service(build_station_s3_service)

    url = described_class.call(attachment, station:)
    uri = URI.parse(url)

    expect(uri.scheme).to eq("http")
    expect(uri.host).to eq("10.11.0.2")
    expect(uri.port).to eq(9000)
    expect(uri.path).to start_with("/media/")
    expect(uri.query).to include("X-Amz-Signature")
    expect(url).not_to include("s3.mediamodus.ru")
    expect(amz_expires(url)).to eq((24.hours + described_class::STABILITY_BUCKET).to_i)
  end

  it "keeps the query stable inside a 24 hour bucket and rotates after it" do
    station, attachment = attachment_for
    stub_blob_service(build_station_s3_service)
    morning = nil
    evening = nil

    travel_to(Time.utc(2026, 9, 2, 1, 0, 0)) do
      morning = described_class.call(attachment, station:)
    end
    travel_to(Time.utc(2026, 9, 2, 23, 0, 0)) do
      evening = described_class.call(attachment, station:)
    end

    expect(evening).to eq(morning)

    travel_to(Time.utc(2026, 9, 3, 1, 0, 0)) do
      next_day = described_class.call(attachment, station:)

      expect(next_day).not_to eq(morning)
      expect(URI.parse(next_day).host).to eq("10.11.0.2")
    end
  end

  it "stretches expiry to a longer package horizon" do
    station, attachment = attachment_for(station_hours: 72)
    stub_blob_service(build_station_s3_service)

    url = described_class.call(attachment, station:)

    expect(amz_expires(url)).to eq((72.hours + described_class::STABILITY_BUCKET).to_i)
  end

  it "does not sign for less than 24 hours when the station horizon is shorter" do
    station, attachment = attachment_for(station_hours: 12)
    stub_blob_service(build_station_s3_service)

    url = described_class.call(attachment, station:)

    expect(amz_expires(url)).to eq((24.hours + described_class::STABILITY_BUCKET).to_i)
  end

  it "caps the signature at the SigV4 maximum" do
    station, attachment = attachment_for(station_hours: 200)
    stub_blob_service(build_station_s3_service)

    url = described_class.call(attachment, station:)

    expect(amz_expires(url)).to eq(7.days.to_i)
  end

  it "keeps a Rails blob path when the station endpoint is not configured" do
    station, attachment = attachment_for
    stub_blob_service(build_station_s3_service(station_endpoint: nil))

    url = described_class.call(attachment, station:)

    expect(url).to include("rails/active_storage")
    expect(url).not_to include("10.11.0.2")
    expect(url).not_to include("s3.mediamodus.ru")
  end

  it "keeps a Rails blob path on the disk service" do
    station, attachment = attachment_for

    url = described_class.call(attachment, station:)

    expect(url).to include("rails/active_storage")
    expect(url).not_to include("10.11.0.2")
  end
end
