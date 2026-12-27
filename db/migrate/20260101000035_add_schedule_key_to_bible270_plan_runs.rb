# frozen_string_literal: true

class AddScheduleKeyToBible270PlanRuns < ActiveRecord::Migration[7.0]
  def up
    add_column :bible270_plan_runs, :schedule_key, :string, null: false, default: 'bible270'
  end

  def down
    if connection.select_value("SELECT 1 FROM bible270_plan_runs WHERE schedule_key <> 'bible270' LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, 'Plan runs on other schedules cannot be converted to Bible 270'
    end

    if connection.adapter_name == 'SQLite'
      # Avoid rebuilding the table while participations reference it.
      execute 'ALTER TABLE bible270_plan_runs DROP COLUMN schedule_key'
    else
      remove_column :bible270_plan_runs, :schedule_key
    end
  end
end
