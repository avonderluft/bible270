# frozen_string_literal: true

require 'test_helper'

if RAILS_LOADED
  require_relative '../db/migrate/20260101000035_add_schedule_key_to_bible270_plan_runs'

  class PlanRunScheduleMigrationTest < Minitest::Test
    class IsolatedRecord < ActiveRecord::Base
      self.abstract_class = true
    end

    def setup
      IsolatedRecord.establish_connection(adapter: 'sqlite3', database: ':memory:')
      @connection = IsolatedRecord.connection
      @connection.create_table(:bible270_plan_runs) do |table|
        table.boolean :current
        table.date :start_date
        table.index :current, unique: true
      end
      @connection.create_table(:bible270_participations) do |table|
        table.references :plan_run, null: false, foreign_key: { to_table: :bible270_plan_runs }
        table.string :schedule_key, null: false, default: 'bible270'
      end
      @connection.create_table(:bible270_checkoffs) do |table|
        table.references :participation, null: false,
                                         foreign_key: { to_table: :bible270_participations, on_delete: :cascade }
        table.integer :day, null: false
      end
      @connection.execute("INSERT INTO bible270_plan_runs (id, current, start_date) VALUES (1, TRUE, '2026-01-01')")
      @connection.execute("INSERT INTO bible270_participations (id, plan_run_id, schedule_key) VALUES (2, 1, 'mcheyne')")
      @connection.execute('INSERT INTO bible270_checkoffs (id, participation_id, day) VALUES (3, 2, 7)')
      @migration = AddScheduleKeyToBible270PlanRuns.new
    end

    def teardown
      IsolatedRecord.connection_pool.disconnect!
    end

    def test_existing_and_new_runs_default_to_bible270_without_changing_participations
      migrate(:up)
      @connection.execute('INSERT INTO bible270_plan_runs (id) VALUES (4)')
      @connection.execute("INSERT INTO bible270_plan_runs (id, schedule_key) VALUES (5, 'mcheyne')")

      column = @connection.columns(:bible270_plan_runs).find { |candidate| candidate.name == 'schedule_key' }
      assert_equal :string, column.type
      refute column.null
      assert_equal 'bible270', column.default
      assert_equal [[1, '2026-01-01', 'bible270'], [4, nil, 'bible270'], [5, nil, 'mcheyne']], run_schedule_rows
      assert_raises(ActiveRecord::NotNullViolation) do
        @connection.execute('INSERT INTO bible270_plan_runs (schedule_key) VALUES (NULL)')
      end
      assert_participation_and_progress_preserved
    end

    def test_sqlite_rollback_preserves_runs_and_foreign_key_dependents
      migrate(:up)
      assert_equal 1, @connection.select_value('PRAGMA foreign_keys')

      migrate(:down)

      refute @connection.column_exists?(:bible270_plan_runs, :schedule_key)
      assert_equal [[1, 1, '2026-01-01']], @connection.select_rows('SELECT id, current, start_date FROM bible270_plan_runs')
      assert_participation_and_progress_preserved
      assert_empty @connection.select_rows('PRAGMA foreign_key_check')
      assert_raises(ActiveRecord::InvalidForeignKey) do
        @connection.execute('INSERT INTO bible270_participations (plan_run_id) VALUES (999)')
      end
    end

    def test_rollback_refuses_to_relabel_even_a_run_without_participations
      migrate(:up)
      @connection.execute("INSERT INTO bible270_plan_runs (id, schedule_key) VALUES (4, 'mcheyne')")

      assert_raises(ActiveRecord::IrreversibleMigration) { migrate(:down) }

      assert_equal [[1, '2026-01-01', 'bible270'], [4, nil, 'mcheyne']], run_schedule_rows
      assert_participation_and_progress_preserved
    end

  private

    def migrate(direction)
      @connection.transaction { @migration.exec_migration(@connection, direction) }
    end

    def run_schedule_rows
      @connection.select_rows('SELECT id, start_date, schedule_key FROM bible270_plan_runs ORDER BY id')
    end

    def assert_participation_and_progress_preserved
      assert_equal [[2, 1, 'mcheyne']], @connection.select_rows('SELECT id, plan_run_id, schedule_key FROM bible270_participations')
      assert_equal [[3, 2, 7]], @connection.select_rows('SELECT id, participation_id, day FROM bible270_checkoffs')
    end
  end
end
