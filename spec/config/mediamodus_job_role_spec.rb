# frozen_string_literal: true

require "rails_helper"

RSpec.describe "mediamodus Solid Queue job role" do # rubocop:disable RSpec/DescribeClass
  let(:deploy_text) { Rails.root.join("config/deploy.mediamodus.yml").read }
  let(:deploy) { YAML.safe_load(deploy_text) }
  let(:base_deploy) { YAML.safe_load(Rails.root.join("config/deploy.yml").read) }
  let(:clear_env) { deploy.dig("env", "clear") }
  let(:web) { deploy.dig("servers", "web") }
  let(:job) { deploy.dig("servers", "job") }

  it "runs Solid Queue in a dedicated job container, not inside Puma" do
    expect(clear_env.fetch("SOLID_QUEUE_IN_PUMA")).to be(false)
    expect(job.fetch("cmd")).to eq("bin/jobs")
    expect(job.fetch("hosts")).to eq([ "95.170.176.130" ])
    expect(job.fetch("stop_timeout")).to eq(180)
  end

  it "only enables the Puma Solid Queue plugin for explicit truthy env values" do
    puma = Rails.root.join("config/puma.rb").read

    expect(puma).to include('%w[1 true yes on].include?(solid_queue_in_puma)')
    expect(puma).to include('ENV["SOLID_QUEUE_IN_PUMA"].to_s.strip.downcase')
  end

  it "keeps web and job on the same mediamodus host with cgroup caps" do
    expect(web.fetch("hosts")).to eq([ "95.170.176.130" ])
    expect(web.dig("options", "cpus")).to eq("2.5")
    expect(web.dig("options", "memory")).to eq("3g")
    expect(job.dig("options", "cpus")).to eq("4")
    expect(job.dig("options", "memory")).to eq("6g")
  end

  it "sizes Puma and Solid Queue for the 8 CPU / 15Gi host" do
    expect(clear_env.fetch("WEB_CONCURRENCY")).to eq(2)
    expect(clear_env.fetch("RAILS_MAX_THREADS")).to eq(5)
    expect(clear_env.fetch("JOB_CONCURRENCY")).to eq(1)
    expect(clear_env.fetch("SOLID_QUEUE_THREADS")).to eq(2)
  end

  it "does not change the default destination (mediabox) job layout" do
    expect(base_deploy.dig("env", "clear", "SOLID_QUEUE_IN_PUMA")).to be(true)
    expect(base_deploy.dig("servers")).not_to have_key("job")
    expect(Rails.root.join("config/deploy.yml").read).to include("#   cmd: bin/jobs")
  end
end
