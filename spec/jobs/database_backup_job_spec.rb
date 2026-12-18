# frozen_string_literal: true

require "rails_helper"

RSpec.describe DatabaseBackupJob, type: :job do
  it "is resolvable by Solid Queue-style safe_constantize" do
    expect("DatabaseBackupJob".safe_constantize).to eq(described_class)
  end

  it "runs pg backup and the tiered cleanup policy" do
    backup = instance_double(OpsBackups::Backup)
    allow(OpsBackups::Backup).to receive(:new).and_return(backup)
    allow(backup).to receive(:db_pg_backup)
    allow(OpsBackups::Backup).to receive(:retain_tiered_cleanup_policy)

    described_class.perform_now(tag: "db_pg_backup", cleanup: "retain_tiered")

    expect(backup).to have_received(:db_pg_backup).with(exclude_tables: [], tag: "db_pg_backup")
    expect(OpsBackups::Backup).to have_received(:retain_tiered_cleanup_policy).with(tag: "db_pg_backup")
  end
end
