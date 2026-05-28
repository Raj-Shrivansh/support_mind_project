module ApplicationCable
  # Value object representing an anonymous widget visitor on a live WebSocket.
  #
  # Visitors are NOT User rows — they're people in a browser holding a Widget
  # JWT minted by WidgetJwt. We still need *something* to identify them by on
  # the WebSocket so ActionCable can dedupe connections and so channels can
  # do tenant + IDOR checks the same way controllers do.
  #
  # GlobalID conformance:
  #   ActionCable uses GlobalID under the hood when identified_by is set to a
  #   model. For value objects, we implement #to_gid_param so the connection
  #   identifier serializes to a stable string ("widget:org_5:abc-123").
  class WidgetVisitor
    attr_reader :organization, :visitor_uuid

    def initialize(organization:, visitor_uuid:)
      @organization = organization
      @visitor_uuid = visitor_uuid
    end

    def organization_id
      organization.id
    end

    def to_gid_param
      "widget:org_#{organization.id}:#{visitor_uuid}"
    end

    def ==(other)
      other.is_a?(WidgetVisitor) &&
        other.organization_id == organization_id &&
        other.visitor_uuid    == visitor_uuid
    end
    alias_method :eql?, :==

    def hash
      [self.class, organization_id, visitor_uuid].hash
    end
  end
end
