class Organization < ApplicationRecord
  has_many :users,             dependent: :restrict_with_error
  has_many :customers,         dependent: :restrict_with_error
  has_many :knowledge_sources, dependent: :destroy
  has_many :ai_logs,           dependent: :destroy # Phase 4.10
  has_many :sla_policies,      dependent: :destroy # Phase 5.6
  has_many :escalation_rules,  dependent: :destroy # Phase 5.2

  enum :plan,   { free: 0, pro: 1, enterprise: 2 }, prefix: true
  enum :status, { active: 0, suspended: 1 },        prefix: true

  validates :name, presence: true, length: { maximum: 120 }
  validates :slug,
            presence: true,
            length: { in: 2..60 },
            format: { with: /\A[a-z0-9][a-z0-9\-]*[a-z0-9]\z/, message: "must be lowercase letters, digits, and hyphens" },
            uniqueness: true

  # Phase 4.2 — Per-org OpenAI chat model. NOT NULL at the DB layer
  # with default `"gpt-4o-mini"` (matching AI::DEFAULT_CHAT_MODEL),
  # so existing rows are backfilled by the migration and new rows
  # default to it. Phase 7 billing will gate `gpt-4o` and larger
  # behind paid plans via a separate admin UI; until then this
  # column is presence-validated but otherwise free-form. The
  # OpenAiClient service (4.4) reads `org.chat_model` directly —
  # no `.presence` fallback needed since NOT NULL guarantees a
  # value is always present.
  validates :chat_model, presence: true, length: { maximum: 64 }

  before_validation :normalize_slug

  # Phase 5.6 — Seed the 4 default SlaPolicy rows (one per Ticket priority)
  # the moment a new org is created. Runs inside the create transaction
  # so a seeding failure rolls back the Organization too — never a half-
  # bootstrapped tenant with no SLA targets.
  #
  # `skip_callback` is the escape hatch for tests that want to manage
  # SlaPolicy rows themselves (rare; the default behavior is "every
  # org has its defaults").
  after_create :seed_sla_policies

  private def seed_sla_policies
    SlaPolicy.seed_defaults_for!(self)
  end
  public

  # Phase 5.8 — Seed the 4 default EscalationRule rows (one per trigger
  # type) on org creation. Same after-create hook shape as the SlaPolicy
  # seed above so the bootstrapping is symmetric: every new tenant lands
  # with a conservative, opinionated default policy that admins refine
  # via the 5.8 admin UI.
  #
  # Gated by `auto_seed_escalation_rules` (defaults to true). Tests
  # globally flip this to false in rails_helper to avoid polluting the
  # AutoEscalator + SlaBreachDetectionJob spec contexts that count
  # rules explicitly. The 5.8 request + model specs re-enable it for
  # their own scope to verify the production contract.
  cattr_accessor :auto_seed_escalation_rules, default: true

  after_create :seed_escalation_rules, if: -> { self.class.auto_seed_escalation_rules }

  private def seed_escalation_rules
    EscalationRule.seed_defaults_for!(self)
  end
  public

  scope :tenants,  -> { where(platform: false) }
  scope :platform, -> { where(platform: true) }

  def self.platform_org
    platform.first or raise "Platform organization not seeded — run bin/rails db:seed"
  end

  def platform?
    self[:platform] == true
  end

  def to_param
    slug
  end

  private

  def normalize_slug
    self.slug = slug.to_s.downcase.strip.presence
  end
end
