class AddJtiToUsers < ActiveRecord::Migration[7.2]
  def change
    # JTI ("JWT ID") is a per-token unique identifier baked into the JWT
    # payload. Devise-JWT's JTIMatcher revocation strategy stores ONE jti
    # per user and compares it on each request — if they don't match, the
    # token is treated as revoked.
    #
    # Effect:
    #   - Signing in mints a new JTI → previous tokens are immediately invalid
    #   - Signing out rotates the JTI → token can never be reused
    #
    # Tradeoff: only one active session per user at a time. For an agent
    # dashboard that's fine; for a multi-device consumer app you'd switch
    # to a denylist strategy (separate `jwt_denylist` table).
    add_column :users, :jti, :string
    add_index  :users, :jti, unique: true

    # Backfill existing rows so the NOT NULL constraint below is safe.
    reversible do |dir|
      dir.up do
        User.reset_column_information
        User.where(jti: nil).find_each do |user|
          user.update_columns(jti: SecureRandom.uuid)
        end
      end
    end

    change_column_null :users, :jti, false
  end
end
