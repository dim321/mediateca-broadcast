# frozen_string_literal: true

require "rails_helper"

RSpec.describe ProcessMediaMetadataJob, type: :job do
  include ActiveJob::TestHelper

  let(:organization) { create(:organization) }
  let(:user) { create(:user, organization: organization) }

  before { ActiveJob::Base.queue_adapter = :test }

  it "marks asset ready with extractor output" do
    allow(described_class).to receive(:perform_later)
    asset = create(:media_asset, :with_png_file, organization: organization, uploaded_by: user)

    result = Media::MetadataExtractor::Result.new(
      duration_seconds: nil,
      duration_ms: nil,
      metadata: { "probe" => "ok" },
      refined_content_kind: "image"
    )
    allow(Media::MetadataExtractor).to receive(:call).and_return(result)
    allow(Media::PreviewGenerator).to receive(:call)

    described_class.perform_now(asset.id)

    asset.reload
    expect(asset).to be_ready
    expect(asset.metadata).to include("probe" => "ok")
    expect(asset.duration_ms).to be_nil
  end

  it "stores audio duration_ms from the original delivery file" do
    allow(described_class).to receive(:perform_later)
    asset = build(:media_asset, organization: organization, uploaded_by: user, content_kind: :audio)
    asset.file.attach(
      io: StringIO.new("source audio"),
      filename: "source.mp3",
      content_type: "audio/mpeg"
    )
    asset.save!
    result = Media::MetadataExtractor::Result.new(
      duration_seconds: 10,
      duration_ms: 10_040,
      metadata: { "probe" => "ok" },
      refined_content_kind: "audio"
    )
    allow(Media::MetadataExtractor).to receive(:call).and_return(result)
    allow(Media::PreviewGenerator).to receive(:call)

    described_class.perform_now(asset.id)

    asset.reload
    expect(asset).to be_ready
    expect(asset.duration_seconds).to eq(10)
    expect(asset.duration_ms).to eq(10_040)
  end

  it "marks failed when processing raises" do
    allow(described_class).to receive(:perform_later)
    asset = create(:media_asset, :with_png_file, organization: organization, uploaded_by: user)
    allow(Media::MetadataExtractor).to receive(:call).and_raise(StandardError, "boom")
    allow(Media::PreviewGenerator).to receive(:call)

    described_class.perform_now(asset.id)

    asset.reload
    expect(asset).to be_failed
    expect(asset.metadata["error"]).to eq("boom")
  end

  it "marks failed when the attached file is missing" do
    allow(described_class).to receive(:perform_later)
    asset = create(:media_asset, :with_png_file, organization: organization, uploaded_by: user)
    asset.file.purge

    described_class.perform_now(asset.id)

    expect(asset.reload).to be_failed
    expect(asset.metadata["error_class"]).to eq("ProcessMediaMetadataJob::MissingFile")
  end

  it "does not mark the asset failed on the first storage timeout" do
    asset = create(:media_asset, :with_png_file, organization: organization, uploaded_by: user)
    clear_enqueued_jobs
    allow(MediaAsset).to receive(:find_by).with(id: asset.id).and_return(asset)
    allow(asset.file.blob).to receive(:open).and_raise(
      Errno::ETIMEDOUT, "user specified timeout for 192.168.1.14:9010"
    )

    expect { described_class.perform_now(asset.id) }.to have_enqueued_job(described_class)
    expect(asset.reload).not_to be_failed
  end

  it "queues video transcoding after metadata extraction" do
    allow(described_class).to receive(:perform_later)
    asset = build(:media_asset, organization: organization, uploaded_by: user)
    asset.file.attach(
      io: StringIO.new("source video"),
      filename: "source.mp4",
      content_type: "video/mp4"
    )
    asset.save!
    result = Media::MetadataExtractor::Result.new(
      duration_seconds: 30,
      duration_ms: 30_000,
      metadata: { "probe" => "ok" },
      refined_content_kind: "video"
    )
    allow(Media::MetadataExtractor).to receive(:call).and_return(result)
    allow(Media::PreviewGenerator).to receive(:call)

    expect { described_class.perform_now(asset.id) }
      .to have_enqueued_job(MediaTranscodeJob).with(asset.id)

    expect(asset.reload).to be_processing
    expect(asset.duration_ms).to be_nil
  end
end
