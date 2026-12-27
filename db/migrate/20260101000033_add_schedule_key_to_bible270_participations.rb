# frozen_string_literal: true

class AddScheduleKeyToBible270Participations < ActiveRecord::Migration[7.0]
  def up
    add_column :bible270_participations, :schedule_key, :string, null: false, default: 'bible270'
  end

  def down
    if connection.select_value("SELECT 1 FROM bible270_participations WHERE schedule_key <> 'bible270' LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, 'Reader attempts on other schedules cannot be converted to Bible 270'
    end

    if connection.adapter_name == 'SQLite'
      # Avoid a table rebuild cascading to check-offs or sync links.
      execute 'ALTER TABLE bible270_participations DROP COLUMN schedule_key'
    else
      remove_column :bible270_participations, :schedule_key
    end
  end
end
