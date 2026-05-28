# A Customer is one of an organization's end-users — the human chatting
# through the widget. NOT a user of OUR SaaS (those are `User`). One row
# per (org, person): the same email at Acme and Globex is two Customer
# rows.
#
# Lifecycle:
#   1. Widget JWT minted in Phase 1.4 (visitor_uuid in the JWT).
#   2. First widget message → Customer row created with just visitor_uuid.
#   3. Visitor types email / host page calls `customer.identify(...)` →
#      same row updated with email + name (NOT a new row).
#
# So `visitor_uuid` is set once, never changes. `email` and `name` arrive
# later and can be edited by both the customer (via widget) and the agent
# (via dashboard, Phase 2.6).
class Customer < ApplicationRecord
  include TenantScoped

  has_many :conversations, dependent: :restrict_with_error

  # Validations ---------------------------------------------------------------

  validates :visitor_uuid,
            presence:   true,
            uniqueness: { case_sensitive: false },
            format:     { with: /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i,
                          message: "must be a UUID" }

  validates :email,
            allow_nil: true,
            length:    { maximum: 255 },
            format:    { with: URI::MailTo::EMAIL_REGEXP },
            uniqueness: { scope: :organization_id, case_sensitive: false }

  validates :name, length: { maximum: 200 }

  # Normalization -------------------------------------------------------------

  # Lowercase + strip emails. The DB unique index already uses LOWER(email),
  # but we normalize at the model layer too so reads (`Customer.find_by(email: ...)`)
  # match without callers having to remember.
  before_validation :normalize_email
  before_validation :strip_name

  # Scopes --------------------------------------------------------------------

  # Quick "do we know who this person is" predicate. Useful in views and
  # the agent dashboard: an anonymous visitor displays as "Anonymous
  # visitor (#{short_uuid})", a known customer displays by name/email.
  scope :anonymous, -> { where(email: nil) }
  scope :known,     -> { where.not(email: nil) }

  # Phase 5.4 — VIP customers. The `vip_customer` EscalationRule
  # trigger (5.3) reads `customer.vip?` to decide whether to escalate.
  # Rails generates the `vip?` predicate automatically from the
  # boolean column; no method definition needed here. The scope is
  # the queryable form — used by future admin views ("list all VIPs
  # in this org") and audit reports.
  scope :vip, -> { where(vip: true) }

  # Helpers -------------------------------------------------------------------

  # Human-readable identifier for the agent dashboard / logs. Falls back
  # to a shortened uuid when nothing else is known.
  def display_name
    return name  if name.present?
    return email if email.present?
    "Visitor #{visitor_uuid.first(8)}"
  end

  def anonymous?
    email.blank?
  end

  private

  def normalize_email
    self.email = email&.strip&.downcase.presence
  end

  def strip_name
    self.name = name&.strip.presence
  end
end
