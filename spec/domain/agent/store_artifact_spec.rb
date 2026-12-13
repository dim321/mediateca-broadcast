# frozen_string_literal: true

require "rails_helper"

RSpec.describe Agent::StoreArtifact do
  let(:png_bytes) { Rails.root.join("spec/fixtures/files/1x1.png").binread }
  let(:mp4_bytes) { Rails.root.join("spec/fixtures/files/clip.mp4").binread }

  before do
    allow_any_instance_of(AgentCommand).to receive(:broadcast_admin_screenshot_preview)
  end

  it "stores a real PNG with identify disabled so magic bytes survive" do
    command = create(:agent_command, command_type: "screenshot", params: {})

    described_class.call(
      command:,
      io: StringIO.new(png_bytes),
      content_type: "image/png"
    )

    command.reload
    expect(command.artifact).to be_attached
    expect(command.artifact.download.b).to eq(png_bytes.b)
    expect(command.artifact.download.b).to start_with(described_class::PNG_MAGIC)
    expect(command.artifact.content_type).to eq("image/png")
    expect(command.artifact.filename.to_s).to eq("screenshot.png")
  end

  it "rejects an HTML error body posing as a PNG" do
    command = create(:agent_command, command_type: "screenshot", params: {})
    html = +"<html><body>Forbidden</body></html>"

    expect {
      described_class.call(command:, io: StringIO.new(html), content_type: "image/png")
    }.to raise_error(described_class::InvalidPayload, /html_body|not_png/)

    expect(command.reload.artifact).not_to be_attached
  end

  it "rejects a truncated non-PNG payload" do
    command = create(:agent_command, command_type: "screenshot", params: {})

    expect {
      described_class.call(command:, io: StringIO.new("png-bytes"), content_type: "image/png")
    }.to raise_error(described_class::InvalidPayload)

    expect(command.reload.artifact).not_to be_attached
  end

  it "stores an mp4 when the ftyp box is present" do
    command = create(:agent_command, command_type: "record", params: { "seconds" => 3 })

    described_class.call(
      command:,
      io: StringIO.new(mp4_bytes),
      content_type: "video/mp4"
    )

    expect(command.reload.artifact.download.b).to eq(mp4_bytes.b)
    expect(command.artifact.content_type).to eq("video/mp4")
  end

  it "raises when the body exceeds MAX_BYTES" do
    command = create(:agent_command, command_type: "screenshot", params: {})
    stub_const("#{described_class}::MAX_BYTES", 4)

    expect {
      described_class.call(command:, io: StringIO.new(png_bytes), content_type: "image/png")
    }.to raise_error(described_class::TooLarge)
  end
end
