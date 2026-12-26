# frozen_string_literal: true

class AddPersonalAttemptsToBible270Participations < ActiveRecord::Migration[7.0]
  def up
    add_column :bible270_participations, :attempt, :integer, null: false, default: 1
    # A restart uses its own started_on even when the site disables personal dates.
    add_column :bible270_participations, :personal_restart, :boolean, null: false, default: false
    add_index :bible270_participations, %i[reader_id plan_run_id attempt], unique: true,
                                                                           name: 'idx_b270_participations_reader_run_attempt'
    remove_index :bible270_participations, name: 'idx_b270_participations_reader_run'
  end

  def down
    if connection.select_value(<<~SQL)
      SELECT 1 FROM bible270_participations
      GROUP BY reader_id, plan_run_id HAVING COUNT(*) > 1 LIMIT 1
    SQL
      raise ActiveRecord::IrreversibleMigration, 'Multiple personal attempts cannot be collapsed without losing progress history'
    end

    add_index :bible270_participations, %i[reader_id plan_run_id], unique: true,
                                                                   name: 'idx_b270_participations_reader_run'
    remove_index :bible270_participations, name: 'idx_b270_participations_reader_run_attempt'
    if connection.adapter_name == 'SQLite'
      # Rails rebuilds this table to remove columns, which can cascade to checkoffs inside the migration transaction.
      execute 'ALTER TABLE bible270_participations DROP COLUMN attempt'
      execute 'ALTER TABLE bible270_participations DROP COLUMN personal_restart'
    else
      remove_columns :bible270_participations, :attempt, :personal_restart
    end
  end
end
