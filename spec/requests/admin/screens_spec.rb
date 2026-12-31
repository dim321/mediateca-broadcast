# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin screens", type: :request do
  let(:operator_org) { create(:organization, :operator) }
  let(:operator) { create(:user, :manager, organization: operator_org) }
  let(:location) { create(:location, name: "Локация 1") }
  let(:other_location) { create(:location, name: "Локация 2") }
  let!(:station) { create(:station, name: "Станция A", location: location) }
  let!(:other_station) { create(:station, name: "Станция B", location: other_location) }

  before { sign_in_as(operator) }

  describe "GET /admin/screens" do
    it "lists screens" do
      create(:screen, station: station, name: "Витрина 1")

      get admin_screens_path

      expect(response).to have_http_status(:success)
      expect(response.body).to include("Витрина 1")
    end
  end

  describe "GET /admin/screens/new" do
    it "renders location, then station, then name, with a suggested name on stations" do
      get new_admin_screen_path

      expect(response).to have_http_status(:success)

      body = response.body
      location_pos = body.index("id=\"screen_location_id\"")
      station_pos = body.index("id=\"screen_station_id\"")
      name_pos = body.index("id=\"screen_name\"")

      expect(location_pos).to be_present.and be < station_pos
      expect(station_pos).to be < name_pos
      expect(body).to include("data-screen-location-select", 'data-auto-fill-name="true"')
      expect(body).to include("data-location-id=\"#{station.location_id}\"")
      expect(body).to include(
        "data-suggested-name=\"#{station.next_screen_name}\"",
        "data-suggested-name=\"#{other_station.next_screen_name}\""
      )
      expect(body).to include(%(selected="selected" value="#{operator_org.id}"))
    end

    it "checks inherit location hours by default and hides the custom hours form" do
      get new_admin_screen_path

      document = Nokogiri::HTML(response.body)
      checkbox = document.at_css("#screen_inherit_operating_hours_from_location")
      hours = document.at_css("[data-screen-form-target='hours']")

      expect(response).to have_http_status(:success)
      expect(checkbox["checked"]).to eq("checked")
      expect(hours["class"]).to include("hidden")
    end
  end

  describe "GET /admin/screens/:id" do
    include ActiveSupport::Testing::TimeHelpers

    it "opens this screen's playlist for the selected date in a new tab" do
      screen = create(:screen, station: station, name: "Витрина 1")

      travel_to(Time.utc(2026, 12, 20, 10, 0, 0)) do
        get admin_screen_path(screen)
      end

      form = Nokogiri::HTML(response.body).at_css("form[data-testid='screen-playlist-form']")
      expect(response).to have_http_status(:success)
      expect(form["action"]).to eq(admin_screen_playlist_path(screen))
      expect(form["target"]).to eq("_blank")
      expect(form.at_css("input[name='date']")["value"]).to eq("2026-12-20")
      expect(form.at_css("input[type='submit']")["value"]).to eq(I18n.t("admin.screens.show_playlist"))
    end

    it "places screenshot and station commands beside the details" do
      screen = create(:screen, station: station, name: "Витрина 1")

      get admin_screen_path(screen)

      expect(response).to have_http_status(:success)
      expect(response.body).to include(
        "lg:grid-cols-2",
        I18n.t("admin.screens.screenshot.title"),
        I18n.t("admin.agent_commands.title")
      )
    end

    it "omits the service theme from the screen details" do
      theme = create(:service_theme, organization: operator_org, name: "УникальнаяТемаСалон")
      screen = create(:screen, station: station, name: "Витрина 1")
      create(:broadcast_portrait, :for_screen, screen: screen, service_theme: theme)

      get admin_screen_path(screen)

      expect(response.body).not_to include("УникальнаяТемаСалон")
    end

    it "links to the screen station" do
      screen = create(:screen, station: station, name: "Витрина 1")

      get admin_screen_path(screen)

      expect(response.body).to include(I18n.t("admin.screens.to_station"), admin_station_path(station))
    end

    it "omits url, buffer_ms and seconds from the station command form" do
      screen = create(:screen, station: station, name: "Витрина 1")

      get admin_screen_path(screen)

      form = Nokogiri::HTML(response.body).at_css("form[action='#{admin_screen_agent_commands_path(screen)}']")
      expect(form.at_css("[name='agent_command[command_type]']")).to be_present
      expect(form.css("[name='agent_command[url]'], [name='agent_command[buffer_ms]'], [name='agent_command[seconds]']")).to be_empty
    end
  end

  describe "GET /admin/screens/:id/edit" do
    it "preselects the screen location and does not auto-fill the name" do
      screen = create(:screen, station: station, name: "Витрина 1")

      get edit_admin_screen_path(screen)

      expect(response).to have_http_status(:success)
      expect(response.body).to include('data-auto-fill-name="false"')
      expect(response.body).to include(%(selected="selected" value="#{location.id}"))
      expect(response.body).to include(%(selected="selected" value="#{station.id}"))
      expect(response.body).to include(%(selected="selected" value="#{operator_org.id}"))
    end

    it "omits theme and pick-strategy fields (they live on the portrait)" do
      screen = create(:screen, station: station, name: "Витрина 1")

      get edit_admin_screen_path(screen)

      expect(response).to have_http_status(:success)
      expect(response.body).to include("screen_template_id")
      expect(response.body).not_to include("screen_service_theme_id")
      expect(response.body).not_to include(
        "screen_header_start_pick_strategy",
        "screen_header_end_pick_strategy",
        "screen_welcome_pick_strategy",
        "screen_close_pick_strategy",
        "screen_neutral_pick_strategy"
      )
    end

    it "shows the current portrait and lists template portraits in the select" do
      screen = create(:screen, station: station, name: "Витрина 1")
      create(:broadcast_portrait, :for_screen, screen: screen, name: "Салонный эфир")
      create(:broadcast_portrait, :template, name: "Ночной шаблон")

      get edit_admin_screen_path(screen)

      select = Nokogiri::HTML(response.body).at_css("#screen_template_id")
      selected = select.at_css("option[selected]")
      expect(response).to have_http_status(:success)
      expect(selected.text).to eq("Салонный эфир")
      expect(selected["value"]).to eq("")
      expect(select.css("option").map { |option| option.text }).to include("Салонный эфир", "Ночной шаблон")
    end

    it "keeps inherit checked when the screen uses location hours" do
      screen = create(:screen, station: station, name: "Витрина 1")

      get edit_admin_screen_path(screen)

      document = Nokogiri::HTML(response.body)
      checkbox = document.at_css("#screen_inherit_operating_hours_from_location")
      hours = document.at_css("[data-screen-form-target='hours']")

      expect(checkbox["checked"]).to eq("checked")
      expect(hours["class"]).to include("hidden")
    end

    it "shows custom hours as 24-hour text fields when inherit is off" do
      hours = Location::OperatingHours::DAY_KEYS.index_with { [ { "start" => "10:00", "end" => "23:59" } ] }
      screen = create(
        :screen,
        station: station,
        name: "Витрина 1",
        inherit_operating_hours_from_location: false,
        operating_hours: hours
      )

      get edit_admin_screen_path(screen)

      document = Nokogiri::HTML(response.body)
      checkbox = document.at_css("#screen_inherit_operating_hours_from_location")
      start_field = document.at_css("input[name='screen[operating_hours][mon][][start]']")
      end_field = document.at_css("input[name='screen[operating_hours][mon][][end]']")

      expect(checkbox["checked"]).to be_nil
      expect(document.at_css("[data-screen-form-target='hours']")["class"]).not_to include("hidden")
      expect(start_field["type"]).to eq("text")
      expect(end_field["type"]).to eq("text")
      expect(start_field["value"]).to eq("10:00")
      expect(end_field["value"]).to eq("23:59")
      expect(start_field["pattern"]).to eq("([01][0-9]|2[0-3]):[0-5][0-9]")
    end

    it "does not reload the edit form while a screenshot command is pending" do
      screen = create(:screen, station: station, name: "Витрина 1")
      create(:agent_command, screen: screen, station: screen.station,
        command_type: "screenshot", status: "pending")

      get edit_admin_screen_path(screen)

      expect(response).to have_http_status(:success)
      expect(response.body).to include("turbo-cable-stream-source")
      expect(response.body).not_to include('http-equiv="refresh"')
    end

    it "places screenshot and station commands beside the form" do
      screen = create(:screen, station: station, name: "Витрина 1")

      get edit_admin_screen_path(screen)

      expect(response).to have_http_status(:success)
      expect(response.body).to include(
        "lg:grid-cols-2",
        I18n.t("admin.screens.screenshot.title"),
        I18n.t("admin.agent_commands.title"),
        I18n.t("admin.screens.to_station"),
        admin_station_path(station)
      )
    end
  end

  describe "audio stations" do
    let!(:audio_station) { create(:station, :audio, name: "Аудио", location: location) }

    it "redirects new when the audio station already has a screen" do
      get new_admin_screen_path, params: { station_id: audio_station.id }

      expect(response).to redirect_to(admin_station_path(audio_station))
      follow_redirect!
      expect(response.body).to include(
        I18n.t("activerecord.errors.models.screen.attributes.station_id.audio_station_full")
      )
    end

    it "rejects creating a second screen for an audio station" do
      expect {
        post admin_screens_path, params: {
          screen: {
            location_id: location.id,
            station_id: audio_station.id,
            name: "Лишний",
            orientation: "landscape"
          }
        }
      }.not_to change(Screen, :count)

      expect(response).to redirect_to(admin_station_path(audio_station))
      follow_redirect!
      expect(response.body).to include(
        I18n.t("activerecord.errors.models.screen.attributes.station_id.audio_station_full")
      )
    end

    it "rejects reassigning the sole audio screen to a video station" do
      screen = audio_station.screens.sole

      patch admin_screen_path(screen), params: {
        screen: {
          location_id: location.id,
          station_id: station.id,
          name: screen.name,
          orientation: screen.orientation
        }
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(screen.reload.station).to eq(audio_station)
      expect(response.body).to include(
        I18n.t("activerecord.errors.models.screen.attributes.base.audio_pseudo_screen_required")
      )
    end

    it "rejects moving a screen onto a full audio station" do
      video_screen = create(:screen, station: station, name: "Видео экран")

      patch admin_screen_path(video_screen), params: {
        screen: {
          location_id: location.id,
          station_id: audio_station.id,
          name: video_screen.name,
          orientation: video_screen.orientation
        }
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(video_screen.reload.station).to eq(station)
      expect(response.body).to include(
        I18n.t("activerecord.errors.models.screen.attributes.station_id.audio_station_full")
      )
    end

    it "rejects destroying the sole screen of an audio station" do
      screen = audio_station.screens.sole

      expect {
        delete admin_screen_path(screen)
      }.not_to change(Screen, :count)

      expect(response).to redirect_to(admin_screens_path)
      follow_redirect!
      expect(response.body).to include(
        I18n.t("activerecord.errors.models.screen.attributes.base.audio_pseudo_screen_required")
      )
    end
  end

  describe "DELETE /admin/screens/:id" do
    it "deletes an unregistered screen even when a playlist still references it" do
      screen = create(:screen, station: station, network_registered: false)
      playlist = create(:playlist, station: station)
      item = create(:playlist_item, playlist: playlist)
      item.playlist_item_screens.delete_all
      create(:playlist_item_screen, playlist_item: item, screen: screen)

      expect {
        delete admin_screen_path(screen)
      }.to change(Screen, :count).by(-1)

      expect(response).to redirect_to(admin_screens_path)
      follow_redirect!
      expect(response.body).to include(I18n.t("admin.crud.destroyed"))
    end

    it "rejects a network-registered screen" do
      screen = create(:screen, station: station, network_registered: true)

      expect {
        delete admin_screen_path(screen)
      }.not_to change(Screen, :count)

      expect(response).to redirect_to(admin_screens_path)
      follow_redirect!
      expect(response.body).to include(I18n.t("admin.screens.destroy_network_registered"))
    end

    it "rejects a screen with an active advertising order" do
      screen = create(:screen, station: station, network_registered: false)
      order = create(:advertising_order, status: :active)
      create(:advertising_order_line, advertising_order: order, screen: screen)

      expect {
        delete admin_screen_path(screen)
      }.not_to change(Screen, :count)

      expect(response).to redirect_to(admin_screens_path)
      follow_redirect!
      expect(response.body).to include(I18n.t("admin.screens.destroy_active_order"))
    end
  end


  describe "POST /admin/screens" do
    it "creates a screen with an explicit name" do
      expect {
        post admin_screens_path, params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: "Витрина 1",
            orientation: "landscape"
          }
        }
      }.to change(Screen, :count).by(1)

      screen = Screen.last
      expect(screen).to have_attributes(name: "Витрина 1", station: station, owner_organization: nil)
      expect(response).to redirect_to(admin_screen_path(screen))
    end

    it "stores no owner when the operator organization is submitted" do
      expect {
        post admin_screens_path, params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: "Флот 1",
            orientation: "landscape",
            owner_organization_id: operator_org.id
          }
        }
      }.to change(Screen, :count).by(1)

      expect(Screen.last.owner_organization).to be_nil
    end

    it "assigns a client owner when a client is selected" do
      client = create(:organization, :client, name: "Командор")

      expect {
        post admin_screens_path, params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: "Витрина 1",
            orientation: "landscape",
            owner_organization_id: client.id
          }
        }
      }.to change(Screen, :count).by(1)

      expect(Screen.last.owner_organization).to eq(client)
    end

    it "fills the default name when name is omitted" do
      expect {
        post admin_screens_path, params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            orientation: "landscape"
          }
        }
      }.to change(Screen, :count).by(1)

      expect(Screen.last.name).to eq("Локация 1-Станция A-screen-1")
    end
  end

  describe "POST /admin/screens with portrait template" do
    it "copies the default portrait onto a newly created screen (AE11)" do
      template = create(:broadcast_portrait, :default, name: "Grid")
      create(:broadcast_portrait_block, :commercial, broadcast_portrait: template, position: 1)

      expect {
        post admin_screens_path, params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: "Витрина 1",
            orientation: "landscape"
          }
        }
      }.to change(Screen, :count).by(1)

      screen = Screen.last
      expect(response).to redirect_to(admin_screen_path(screen))
      expect(screen.broadcast_portrait.name).to eq("Grid")
      expect(screen.broadcast_portrait.blocks.map(&:kind)).to eq(%w[commercial])
      expect(screen.broadcast_portrait.is_default).to be(false)
    end

    it "still creates the screen when there is no default template" do
      post admin_screens_path, params: {
        screen: {
          location_id: location.id,
          station_id: station.id,
          name: "Витрина 1",
          orientation: "landscape"
        }
      }

      screen = Screen.last
      expect(response).to redirect_to(admin_screen_path(screen))
      expect(screen.broadcast_portrait).to be_nil
    end

    it "copies the chosen template onto a newly created screen" do
      create(:broadcast_portrait, :default, name: "Grid")
      chosen = create(:broadcast_portrait, :template, name: "Lobby grid")
      create(:broadcast_portrait_block, :commercial, broadcast_portrait: chosen, position: 1)

      post admin_screens_path, params: {
        screen: {
          location_id: location.id,
          station_id: station.id,
          name: "Витрина 1",
          orientation: "landscape",
          template_id: chosen.id
        }
      }

      screen = Screen.last
      expect(screen.broadcast_portrait.name).to eq("Lobby grid")
    end

    it "rejects assigning a screen portrait as a template" do
      other = create(:broadcast_portrait, :for_screen)

      expect {
        post admin_screens_path, params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: "Витрина 1",
            orientation: "landscape",
            template_id: other.id
          }
        }
      }.not_to change(Screen, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(Screen.human_attribute_name(:template_id))
    end
  end

  describe "PATCH /admin/screens" do
    include ActiveJob::TestHelper

    it "replaces the screen portrait when a template is chosen on update" do
      screen = create(:screen, station: station, name: "Витрина 1")
      create(:broadcast_portrait, :for_screen, screen: screen, name: "Old grid")
      replacement = create(:broadcast_portrait, :template, name: "Night grid")
      create(:broadcast_portrait_block, :filler, broadcast_portrait: replacement, position: 1)

      expect {
        patch admin_screen_path(screen), params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: screen.name,
            orientation: "landscape",
            template_id: replacement.id
          }
        }
      }.to have_enqueued_job(Playlists::GenerateForDateJob).at_least(:once)

      expect(response).to redirect_to(admin_screen_path(screen))
      expect(screen.reload.broadcast_portrait.name).to eq("Night grid")
      expect(screen.broadcast_portrait.blocks.map(&:kind)).to eq(%w[filler])
    end

    it "ignores a posted service_theme_id on the screen form" do
      theme = create(:service_theme, organization: operator_org, name: "Салон")
      screen = create(:screen, station: station, name: "Витрина 1")
      create(:broadcast_portrait, :for_screen, screen: screen, name: "Old grid")

      patch admin_screen_path(screen), params: {
        screen: {
          location_id: location.id,
          station_id: station.id,
          name: screen.name,
          orientation: "landscape",
          service_theme_id: theme.id
        }
      }

      portrait = screen.reload.broadcast_portrait
      expect(response).to redirect_to(admin_screen_path(screen))
      expect(portrait.service_theme).to be_nil
      expect(portrait.blocks.where(kind: "service_welcome")).to be_empty
    end

    it "ignores posted pick strategies on the screen form" do
      theme = create(:service_theme, organization: operator_org, name: "Салон")
      screen = create(:screen, station: station, name: "Витрина 1")
      portrait = create(:broadcast_portrait, :for_screen, screen: screen, service_theme: theme)
      Portraits::ApplyServiceTheme.call(portrait: portrait, theme: theme)

      patch admin_screen_path(screen), params: {
        screen: {
          location_id: location.id,
          station_id: station.id,
          name: screen.name,
          orientation: "landscape",
          header_start_pick_strategy: "random",
          welcome_pick_strategy: "ordered",
          neutral_pick_strategy: "random"
        }
      }

      portrait.reload
      expect(response).to redirect_to(admin_screen_path(screen))
      expect(portrait.service_theme).to eq(theme)
      expect(portrait.blocks.find_by!(kind: "service_header_start").pick_strategy).to eq("sequential")
      expect(portrait.blocks.find_by!(kind: "service_welcome").pick_strategy).to eq("sequential")
      expect(portrait.blocks.find_by!(kind: "filler").pick_strategy).to eq("sequential")
    end

    it "does not enqueue regen when name or orientation change and the portrait stays" do
      screen = create(:screen, station: station, name: "Витрина 1", orientation: :landscape)
      portrait = create(:broadcast_portrait, :for_screen, screen: screen, name: "Салонный эфир")

      expect {
        patch admin_screen_path(screen), params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: "Витрина 2",
            orientation: "portrait",
            template_id: "",
            inherit_operating_hours_from_location: "1"
          }
        }
      }.not_to have_enqueued_job(Playlists::GenerateForDateJob)

      screen.reload
      expect(response).to redirect_to(admin_screen_path(screen))
      expect(screen).to have_attributes(name: "Витрина 2", orientation: "portrait")
      expect(screen.broadcast_portrait).to eq(portrait)
    end

    it "does not enqueue regen when custom hours are submitted unchanged" do
      hours = Location::OperatingHours::DAY_KEYS.index_with { [ { "start" => "10:00", "end" => "23:59" } ] }
      screen = create(
        :screen,
        station: station,
        name: "Витрина 1",
        inherit_operating_hours_from_location: false,
        operating_hours: hours
      )
      create(:broadcast_portrait, :for_screen, screen: screen, name: "Салонный эфир")

      expect {
        patch admin_screen_path(screen), params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: "Витрина 1",
            orientation: "landscape",
            template_id: "",
            inherit_operating_hours_from_location: "0",
            operating_hours: hours.transform_values { |windows| windows.map { |window| { start: window["start"], end: window["end"] } } }
          }
        }
      }.not_to have_enqueued_job(Playlists::GenerateForDateJob)
    end

    it "enqueues regen when custom hours are saved (AE12)" do
      screen = create(:screen, station: station, name: "Витрина 1")

      expect {
        patch admin_screen_path(screen), params: {
          screen: {
            location_id: location.id,
            station_id: station.id,
            name: screen.name,
            orientation: "landscape",
            inherit_operating_hours_from_location: false,
            operating_hours: { "wed" => [ { start: "08:00", end: "22:00" } ] }
          }
        }
      }.to have_enqueued_job(Playlists::GenerateForDateJob).at_least(:once)

      expect(screen.reload.inherit_operating_hours_from_location).to be(false)
      expect(screen.operating_hours["wed"].first["start"]).to eq("08:00")
    end
  end

  describe "GET /admin/screens/new with portrait template" do
    it "renders a portrait template select and preselects the default" do
      default = create(:broadcast_portrait, :default, name: "Grid")
      create(:broadcast_portrait, :template, name: "Night")

      get new_admin_screen_path

      expect(response).to have_http_status(:success)
      expect(response.body).to include(
        "screen_template_id",
        "Grid",
        "Night",
        %(selected="selected" value="#{default.id}")
      )
      expect(response.body).not_to include("screen_service_theme_id")
      expect(response.body).not_to include(
        "screen_header_start_pick_strategy",
        "screen_neutral_pick_strategy"
      )
    end
  end

  describe "agent commands" do
    let(:screen) { create(:screen, station:) }

    it "offers only screen commands" do
      get admin_screen_path(screen)

      expect(response).to have_http_status(:success)
      expect(response.body).not_to include(%(value="fetch_screens"))
    end

    it "queues a record command with the default length when seconds are omitted" do
      post admin_screen_agent_commands_path(screen), params: {
        agent_command: { command_type: "record" }
      }

      expect(response).to redirect_to(admin_screen_path(screen))
      command = screen.agent_commands.pending.sole
      expect(command.command_type).to eq("record")
      expect(command.params["seconds"]).to eq(10)
    end

    it "shows the latest screenshot preview with open and download links" do
      command = create(:agent_command, screen: screen, station: screen.station,
        command_type: "screenshot", status: "acked", issued_at: 1.hour.ago,
        succeeded: true, finished_at: 1.hour.ago)
      command.artifact.attach(io: StringIO.new("png-bytes"), filename: "screenshot.png", content_type: "image/png")

      get admin_screen_path(screen)

      expect(response).to have_http_status(:success)
      expect(response.body).to include(I18n.t("admin.screens.screenshot.title"))
      expect(response.body).to include(I18n.t("admin.screens.screenshot.open"))
      expect(response.body).to include(I18n.t("admin.screens.screenshot.download"))
      expect(response.body).to include(%(id="#{ActionView::RecordIdentifier.dom_id(screen, :screenshot_preview)}"))
      expect(response.body).to include("turbo-cable-stream-source")
      expect(response.body).not_to include('http-equiv="refresh"')
    end

    it "polls while a screenshot command is still pending" do
      create(:agent_command, screen: screen, station: screen.station,
        command_type: "screenshot", status: "pending")

      get admin_screen_path(screen)

      expect(response.body).to include('http-equiv="refresh"')
      expect(response.body).to include(I18n.t("admin.screens.screenshot.empty"))
    end

    it "queues a restart_stream that the agent poll can see" do
      token = SecureRandom.hex(16)
      station.assign_agent_token!(token)

      post admin_screen_agent_commands_path(screen), params: {
        agent_command: { command_type: "restart_stream", url: "", buffer_ms: "", seconds: "" }
      }

      expect(response).to redirect_to(admin_screen_path(screen))
      command = screen.agent_commands.pending.sole
      expect(command.command_type).to eq("restart_stream")
      expect(command.params).to eq({})

      get "/api/agent/v1/commands", headers: agent_authorization_headers(token), as: :json
      expect(response.parsed_body["commands"].map { |row| row["id"] }).to eq([ command.public_id ])
    end

    it "queues a screenshot whose upload url is on this host" do
      allow_any_instance_of(AgentCommand).to receive(:broadcast_admin_screenshot_preview)

      post admin_screen_agent_commands_path(screen), params: {
        agent_command: { command_type: "screenshot", url: "https://evil.example/put", buffer_ms: "", seconds: "" }
      }

      command = screen.agent_commands.pending.sole
      expect(command.params["upload_url"]).to include("/api/agent/uploads/")
      expect(command.params["upload_url"]).not_to include("evil.example")

      token = command.params["upload_url"].split("/uploads/").last
      png = Rails.root.join("spec/fixtures/files/1x1.png").binread
      put "/api/agent/uploads/#{token}", params: png, headers: { "CONTENT_TYPE" => "image/png" }
      expect(response).to have_http_status(:no_content)
      expect(command.reload.artifact.download.b).to eq(png.b)
      expect(command.artifact.download.b).to start_with(Agent::StoreArtifact::PNG_MAGIC)
    end


    it "rejects a non-https apk url and leaves the queue empty" do
      post admin_screen_agent_commands_path(screen), params: {
        agent_command: { command_type: "install_apk", url: "http://files.example/app.apk", buffer_ms: "", seconds: "" }
      }

      expect(response).to redirect_to(admin_screen_path(screen))
      expect(screen.agent_commands).to be_empty
      follow_redirect!
      expect(response.body).to include(I18n.t("admin.agent_commands.errors.url_must_be_https"))
    end
  end
end
