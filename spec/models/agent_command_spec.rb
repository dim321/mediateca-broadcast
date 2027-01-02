# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: agent_commands
#
#  id           :bigint           not null, primary key
#  command_type :string           not null
#  finished_at  :datetime
#  issued_at    :datetime         not null
#  params       :jsonb            not null
#  result_error :string
#  status       :string           default("pending"), not null
#  succeeded    :boolean
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  public_id    :string           not null
#  screen_id    :bigint
#  station_id   :bigint           not null
#
# Indexes
#
#  index_agent_commands_on_pending_fetch_screens  (station_id) UNIQUE WHERE (((status)::text = 'pending'::text) AND ((command_type)::text = 'fetch_screens'::text))
#  index_agent_commands_on_public_id              (public_id) UNIQUE
#  index_agent_commands_on_screen_id              (screen_id)
#  index_agent_commands_on_station_id             (station_id)
#  index_agent_commands_on_station_id_and_status  (station_id,status)
#
# Foreign Keys
#
#  fk_rails_...  (screen_id => screens.id)
#  fk_rails_...  (station_id => stations.id)
#
RSpec.describe AgentCommand, type: :model do
  describe "command types" do
    it "separates screen and station commands" do
      expect(described_class::SCREEN_TYPES).not_to include("fetch_screens")
      expect(described_class::STATION_TYPES).to eq(
        %w[fetch_screens report_telemetry sync_package flush_play_events]
      )
      expect(described_class::TYPES).to contain_exactly(
        *described_class::SCREEN_TYPES,
        *described_class::STATION_TYPES
      )
    end
  end

  describe "command scope" do
    it "allows fetch_screens without a screen" do
      expect(build(:agent_command, :fetch_screens)).to be_valid
    end

    it "allows report_telemetry without a screen" do
      expect(build(:agent_command, :report_telemetry)).to be_valid
    end

    it "rejects a screen command without a screen" do
      command = build(:agent_command, screen: nil)

      expect(command).not_to be_valid
      expect(command.errors[:screen]).to be_present
    end

    it "rejects fetch_screens with a screen" do
      command = build(:agent_command, :fetch_screens, screen: create(:screen))

      expect(command).not_to be_valid
      expect(command.errors[:screen]).to be_present
    end

    it "rejects a screen from another station" do
      command = build(:agent_command, screen: create(:screen))

      expect(command).not_to be_valid
      expect(command.errors[:screen]).to be_present
    end
  end

  describe "pending fetch_screens uniqueness" do
    it "allows only one pending command per station at the database level" do
      station = create(:station)
      create(:agent_command, :fetch_screens, station: station)

      expect do
        create(:agent_command, :fetch_screens, station: station)
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "pending sync_package uniqueness" do
    it "allows only one pending sync_package per station" do
      station = create(:station)
      create(:agent_command, :sync_package, station: station)

      expect do
        create(:agent_command, :sync_package, station: station)
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe ".latest_screenshot_for" do
    let(:screen) { create(:screen) }

    it "returns the newest screenshot that has an attached artifact" do
      older = create(:agent_command, screen: screen, station: screen.station,
        command_type: "screenshot", issued_at: 2.hours.ago)
      newer = create(:agent_command, screen: screen, station: screen.station,
        command_type: "screenshot", issued_at: 1.hour.ago)
      create(:agent_command, screen: screen, station: screen.station,
        command_type: "screenshot", issued_at: Time.current)
      create(:agent_command, screen: screen, station: screen.station,
        command_type: "record", issued_at: Time.current)

      older.artifact.attach(io: StringIO.new("old"), filename: "screenshot.png", content_type: "image/png")
      newer.artifact.attach(io: StringIO.new("new"), filename: "screenshot.png", content_type: "image/png")

      expect(described_class.latest_screenshot_for(screen)).to eq(newer)
    end

    it "returns nil when no screenshot has an artifact" do
      create(:agent_command, screen: screen, station: screen.station, command_type: "screenshot")

      expect(described_class.latest_screenshot_for(screen)).to be_nil
    end
  end

  describe "#broadcast_admin_screenshot_preview" do
    let(:screen) { create(:screen) }
    let(:command) do
      create(:agent_command, screen: screen, station: screen.station, command_type: "screenshot")
    end

    it "broadcasts a replace for the screen screenshot stream" do
      command.artifact.attach(io: StringIO.new("png"), filename: "screenshot.png", content_type: "image/png")
      allow(command).to receive(:broadcast_replace_to)

      command.broadcast_admin_screenshot_preview

      expect(command).to have_received(:broadcast_replace_to).with(
        [ screen, :screenshot ],
        hash_including(
          target: ActionView::RecordIdentifier.dom_id(screen, :screenshot_preview),
          partial: "admin/screens/screenshot_preview",
          locals: { screen: screen, command: command }
        )
      )
    end

    it "does nothing for non-screenshot commands" do
      other = create(:agent_command, screen: screen, station: screen.station, command_type: "record")
      other.artifact.attach(io: StringIO.new("mp4"), filename: "record.mp4", content_type: "video/mp4")
      allow(other).to receive(:broadcast_replace_to)

      other.broadcast_admin_screenshot_preview

      expect(other).not_to have_received(:broadcast_replace_to)
    end
  end
end
