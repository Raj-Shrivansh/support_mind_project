class CreateOrganizations < ActiveRecord::Migration[7.2]
  def change
    create_table :organizations do |t|
      t.string  :name,            null: false
      t.string  :slug,            null: false
      t.integer :plan,            null: false, default: 0
      t.integer :status,          null: false, default: 0
      t.datetime :trial_ends_at
      t.boolean :platform,        null: false, default: false

      t.timestamps
    end

    add_index :organizations, :slug,     unique: true
    add_index :organizations, :platform, unique: true, where: "platform = true"
  end
end
