# frozen_string_literal: true

require "rails_helper"

# Phase 6.7 — MatviewRefreshJob.
RSpec.describe MatviewRefreshJob, type: :job do
  it "enqueues on the :default queue" do
    expect(MatviewRefreshJob.new.queue_name).to eq("default")
  end

  it "delegates to OrgDailyStat.refresh!" do
    expect(OrgDailyStat).to receive(:refresh!)
    MatviewRefreshJob.perform_now
  end

  it "actually populates the matview when run (integration)" do
    org = create(:organization, slug: "mrj-#{SecureRandom.hex(3)}", name: "Acme")
    TenantScoped.with_tenant(org) do
      cust = create(:customer, organization: org, email: "mrj@x.dev")
      create(:conversation, organization: org, customer: cust, created_at: Time.utc(2026, 5, 20, 12))
    end

    # The job's default refresh! is concurrently:true, but the matview is
    # unpopulated at example start (transactional rollback), so it falls
    # back to a non-concurrent REFRESH — which is transaction-safe and
    # sees the row created above.
    MatviewRefreshJob.perform_now

    row = OrgDailyStat.for_org(org).find_by(day: Date.new(2026, 5, 20))
    expect(row).to be_present
    expect(row.conversations_count).to eq(1)
  end
end
