# frozen_string_literal: true

require 'test_helper'

if RAILS_LOADED
  require_relative '../db/migrate/20260101000032_add_personal_attempts_to_bible270_participations'

  class PersonalAttemptsMigrationTest < Minitest::Test
    class IsolatedRecord < ActiveRecord::Base
      self.abstract_class = true
    end

    def setup
      IsolatedRecord.establish_connection(adapter: 'sqlite3', database: ':memory:')
      @connection = IsolatedRecord.connection
      @connection.create_table(:bible270_participations) do |table|
        table.integer :reader_id, null: false
        table.integer :plan_run_id, null: false
        table.date :started_on
        table.index %i[reader_id plan_run_id], unique: true, name: 'idx_b270_participations_reader_run'
      end
      @connection.create_table(:bible270_checkoffs) do |table|
        table.references :participation, null: false,
                                         foreign_key: { to_table: :bible270_participations, on_delete: :cascade }
      end
      @connection.execute("INSERT INTO bible270_participations (reader_id, plan_run_id, started_on) VALUES (1, 1, '2026-01-01')")
      @connection.execute('INSERT INTO bible270_checkoffs (participation_id) VALUES (1)')
      @migration = AddPersonalAttemptsToBible270Participations.new
    end

    def teardown
      IsolatedRecord.connection_pool.disconnect!
    end

    def test_upgrade_preserves_existing_rows_and_enforces_uniqueness_per_attempt
      migrate(:up)
      @connection.execute('INSERT INTO bible270_participations (reader_id, plan_run_id) VALUES (2, 1)')
      insert_restart

      assert_equal [[1, 1, 1, 0, '2026-01-01'], [2, 1, 1, 0, nil], [1, 1, 2, 1, '2026-02-01']], participation_rows
      assert_equal [1], @connection.select_values('SELECT participation_id FROM bible270_checkoffs')
      assert_raises(ActiveRecord::RecordNotUnique) { insert_restart }
      %w[attempt personal_restart].each do |column|
        assert_raises(ActiveRecord::NotNullViolation) do
          @connection.execute("INSERT INTO bible270_participations (reader_id, plan_run_id, #{column}) VALUES (3, 1, NULL)")
        end
      end
    end

    def test_rollback_restores_the_previous_schema_without_losing_progress
      migrate(:up)
      migrate(:down)

      refute @connection.column_exists?(:bible270_participations, :attempt)
      refute @connection.column_exists?(:bible270_participations, :personal_restart)
      assert_equal ['2026-01-01'], @connection.select_values('SELECT started_on FROM bible270_participations')
      assert_equal [1], @connection.select_values('SELECT participation_id FROM bible270_checkoffs')
      assert_raises(ActiveRecord::RecordNotUnique) do
        @connection.execute('INSERT INTO bible270_participations (reader_id, plan_run_id) VALUES (1, 1)')
      end
    end

    def test_rollback_fails_without_changing_schema_or_data_when_multiple_attempts_exist
      migrate(:up)
      insert_restart

      assert_raises(ActiveRecord::IrreversibleMigration) { migrate(:down) }
      assert_equal [[1, 1, 1, 0, '2026-01-01'], [1, 1, 2, 1, '2026-02-01']], participation_rows
      assert_equal [1], @connection.select_values('SELECT participation_id FROM bible270_checkoffs')
      assert_raises(ActiveRecord::RecordNotUnique) { insert_restart }
    end

  private

    def migrate(direction)
      @connection.transaction { @migration.exec_migration(@connection, direction) }
    end

    def insert_restart
      @connection.execute(<<~SQL)
        INSERT INTO bible270_participations (reader_id, plan_run_id, attempt, personal_restart, started_on)
        VALUES (1, 1, 2, TRUE, '2026-02-01')
      SQL
    end

    def participation_rows
      @connection.select_rows('SELECT reader_id, plan_run_id, attempt, personal_restart, started_on FROM bible270_participations ORDER BY id')
    end
  end
end
