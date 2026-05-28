class CreateUsers < ActiveRecord::Migration[7.2]
  def change
    create_table :users do |t|
      ## Identity
      t.string  :email,              null: false, default: ""
      t.string  :name,               null: false, default: ""
      t.integer :role,               null: false, default: 2

      ## Tenancy
      t.references :organization, null: false, foreign_key: true

      ## Devise :database_authenticatable
      t.string :encrypted_password, null: false, default: ""

      ## Devise :recoverable
      t.string   :reset_password_token
      t.datetime :reset_password_sent_at

      ## Devise :rememberable
      t.datetime :remember_created_at

      ## Devise :trackable
      t.integer  :sign_in_count,      default: 0, null: false
      t.datetime :current_sign_in_at
      t.datetime :last_sign_in_at
      t.string   :current_sign_in_ip
      t.string   :last_sign_in_ip

      ## Devise :confirmable
      t.string   :confirmation_token
      t.datetime :confirmed_at
      t.datetime :confirmation_sent_at
      t.string   :unconfirmed_email

      ## Devise :lockable
      t.integer  :failed_attempts, default: 0, null: false
      t.string   :unlock_token
      t.datetime :locked_at

      t.timestamps
    end

    add_index :users, [:organization_id, :email], unique: true
    add_index :users, :reset_password_token, unique: true
    add_index :users, :confirmation_token,   unique: true
    add_index :users, :unlock_token,         unique: true
  end
end
