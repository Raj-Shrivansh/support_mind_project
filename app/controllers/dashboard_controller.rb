class DashboardController < ApplicationController
  # Phase 4.5.5 — All stats computation lives in DashboardStatsService.
  # The controller's job is to authorize and hand the service result to
  # the view. If you find yourself adding SQL or `rand(...)` calls here,
  # that logic belongs in the service.
  def show
    authorize current_user, :show?
    @stats = DashboardStatsService.call(organization: Current.organization)
  end
end
