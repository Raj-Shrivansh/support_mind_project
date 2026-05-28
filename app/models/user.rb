class User < ApplicationRecord
  # ---------------------------------------------------------------------------
  # Auth strategies
  # ---------------------------------------------------------------------------
  # Two Warden strategies, one User. The first six modules are session-cookie
  # auth for the web dashboard. :jwt_authenticatable + JTIMatcher add a
  # Bearer-token strategy for the API. Same `current_user` regardless.
  #
  # We deliberately omit :validatable — see Phase 1.3 note (§ battle scars).
  devise :database_authenticatable,
         :registerable,
         :recoverable,
         :rememberable,
         :trackable,
         :confirmable,
         :lockable,
         :jwt_authenticatable,
         jwt_revocation_strategy: self

  include Devise::JWT::RevocationStrategies::JTIMatcher

  belongs_to :organization

  # Conversations this user (as an agent) has claimed. Nullable FK on
  # conversations.assigned_user_id — agents can unclaim freely.
  has_many :assigned_conversations,
           class_name:  "Conversation",
           foreign_key: :assigned_user_id,
           dependent:   :nullify

  enum :role, { super_admin: 0, org_admin: 1, agent: 2 }, prefix: true

  validates :name, presence: true, length: { maximum: 120 }

  validates :email,
            presence: true,
            length:     { maximum: 255 },
            format:     { with: URI::MailTo::EMAIL_REGEXP },
            uniqueness: { scope: :organization_id, case_sensitive: false }

  validates :password,
            presence: true,
            length: { in: 8..128 },
            confirmation: true,
            if: :password_required?

  validates :password_confirmation, presence: true, if: :password_required?

  validate :super_admins_belong_to_platform_org

  scope :real, -> { where.not(role: :super_admin) }

  def display_name
    name.presence || email
  end

  private

  def password_required?
    !persisted? || !password.nil? || !password_confirmation.nil?
  end

  def super_admins_belong_to_platform_org
    return unless role_super_admin?
    return if organization&.platform?

    errors.add(:organization, "super admins must belong to the platform organization")
  end
end
