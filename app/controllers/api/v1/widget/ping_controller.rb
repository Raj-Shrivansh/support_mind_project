# GET /api/v1/widget/ping — health check for the widget auth path.
#
# Phase 2 will replace this with real conversation/message endpoints. For now,
# it's the simplest possible "your visitor token works" smoke test.

class Api::V1::Widget::PingController < Api::V1::Widget::BaseController
  def show
    render json: {
      ok:           true,
      organization: Current.organization.slug,
      visitor_uuid: Current.visitor_uuid,
      server_time:  Time.current.iso8601
    }
  end
end
