# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin solid queue status", type: :request do
  let(:operator_org) { create(:organization, :operator) }
  let(:operator) { create(:user, :manager, organization: operator_org) }
  let(:client) { create(:organization, :client) }
  let(:client_user) { create(:user, :manager, organization: client) }

  describe "authentication" do
    it "redirects guests to login" do
      get admin_solid_queue_path

      expect(response).to redirect_to(login_path)
    end

    it "denies client organization users" do
      sign_in_as(client_user)
      get admin_solid_queue_path

      expect(response).to redirect_to(login_path)
    end
  end

  context "when signed in as operator" do
    before { sign_in_as(operator) }

    it "renders Flowbite status counts from Solid Queue tables" do
      job = SolidQueue::Job.create!(
        queue_name: "default",
        class_name: "MediaTranscodeJob",
        arguments: {},
        priority: 0,
        active_job_id: SecureRandom.uuid,
        scheduled_at: Time.current
      )
      SolidQueue::ReadyExecution.create!(job: job, queue_name: "default", priority: 0)

      get admin_solid_queue_path

      expect(response).to have_http_status(:success)
      expect(response.body).to include("/assets/admin-")
      expect(response.body).to include(I18n.t("admin.nav.solid_queue"))
      expect(response.body).to include('data-testid="solid-queue-count-pending"')
      expect(response.body).to include("MediaTranscodeJob")
      expect(response.body).not_to include("app-container")
    end

    it "links solid queue from the admin sidebar" do
      get admin_root_path

      expect(response.body).to include(admin_solid_queue_path)
      expect(response.body).to include(I18n.t("admin.nav.solid_queue"))
    end
  end
end
