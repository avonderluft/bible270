# frozen_string_literal: true

class AddOriginToBible270Comments < ActiveRecord::Migration[7.0]
  def up
    add_column :bible270_comments, :schedule_key, :string, default: 'bible270', null: false
    add_column :bible270_comments, :passage_reference_snapshot, :text
  end

  def down
    if connection.select_value("SELECT 1 FROM bible270_comments WHERE schedule_key <> 'bible270' OR passage_reference_snapshot IS NOT NULL LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, 'Rolling back would discard saved reflection origins'
    end

    # Rebuilding comments in SQLite can cascade to replies and likes.
    if connection.adapter_name == 'SQLite'
      execute 'ALTER TABLE bible270_comments DROP COLUMN passage_reference_snapshot'
      execute 'ALTER TABLE bible270_comments DROP COLUMN schedule_key'
    else
      remove_columns :bible270_comments, :passage_reference_snapshot, :schedule_key
    end
  end
end
