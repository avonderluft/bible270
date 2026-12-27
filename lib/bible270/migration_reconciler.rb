# frozen_string_literal: true

require 'json'

module Bible270
  # Repairs schema_migrations after a database is copied without matching migration
  # bookkeeping. A migration is safe to mark only when every table, column and
  # current index it contributes is already present.
  class MigrationReconciler
    Status = Struct.new(:migration, :missing, keyword_init: true) do
      def complete? = missing.empty?
    end

    PARTICIPATION_ATTEMPT_INDEX = {
      columns: %w[reader_id plan_run_id attempt].freeze,
      unique: true,
      name: 'idx_b270_participations_reader_run_attempt'
    }.freeze

    CHECKS = {
      'CreateBible270Readers' => :check_readers,
      'CreateBible270Checkoffs' => :check_checkoffs,
      'CreateBible270Comments' => :check_comments,
      'CreateBible270SignInTokens' => :check_sign_in_tokens,
      'AddNamesToBible270Readers' => :check_names,
      'AddApprovalToBible270Comments' => :check_approval,
      'CreateBible270Settings' => :check_settings,
      'AddBibleVersionToBible270Readers' => :check_bible_version,
      'AddPartToBible270Checkoffs' => :check_checkoff_parts,
      'AddRememberTokenToBible270Readers' => :check_remember_token,
      'AddMentionNoticesToBible270Readers' => :check_mention_notices,
      'AddParentToBible270Comments' => :check_comment_parent,
      'CreateBible270Likes' => :check_likes,
      'AddBlueLetterBibleToBible270Readers' => :check_blue_letter_bible,
      'AddPassageSourceToBible270Readers' => :check_passage_source,
      'AddDailyRemindersToBible270Readers' => :check_daily_reminders,
      'AddReflectionsSeenAtToBible270Readers' => :check_reflections_seen_at,
      'AddAllCommentNoticesToBible270Readers' => :check_all_comment_notices,
      'ChangePassageSourceDefaultToBibleCom' => :check_passage_source_default,
      'AddCompletionDoveDisabledToBible270Readers' => :check_completion_dove_disabled,
      'AddBodyFormatToBible270Comments' => :check_comment_body_format,
      'ChangeAllCommentNoticesDefaultToTrue' => :check_all_comment_notices_default,
      'AddDisplayModeToBible270Readers' => :check_display_mode,
      'CreateBible270PlanRuns' => :check_plan_runs,
      'AddAdminToBible270Readers' => :check_admin,
      'AddRevertToBible270PlanRuns' => :check_run_revert,
      'CreateBible270ScriptureFrames' => :check_scripture_frames,
      'CreateBible270ProgressSync' => :check_progress_sync,
      'AddScriptureFrameRotationToBible270Readers' => :check_scripture_frame_rotation,
      'AddPlus95EnabledToBible270PlanRuns' => :check_plus95_enabled,
      'AddPlus95OverrideToBible270Participations' => :check_plus95_override,
      'AddPersonalAttemptsToBible270Participations' => :check_personal_attempts,
      'AddScheduleKeyToBible270Participations' => :check_participation_schedule,
      'AddOriginToBible270Comments' => :check_comment_origin,
      'AddScheduleKeyToBible270PlanRuns' => :check_plan_run_schedule,

      'CreateActiveStorageTables' => :check_active_storage
    }.freeze

    def self.for_current_database
      context = ActiveRecord::MigrationContext.new(ActiveRecord::Migrator.migrations_paths)
      new(connection: ActiveRecord::Base.connection, migration_context: context)
    end

    def initialize(connection:, migration_context:)
      @connection = connection
      @migration_context = migration_context
    end

    def statuses
      applied = migration_context.get_all_versions.map(&:to_i)
      migration_context.migrations.filter_map do |migration|
        check = CHECKS[migration.name]
        next unless check
        next if applied.include?(migration.version.to_i)

        Status.new(migration: migration, missing: public_send(check))
      end
    end

    def mark_applied!(status)
      raise ArgumentError, "#{status.migration.name} is not reflected in the schema" unless status.complete?

      migration_context.schema_migration.create_version(status.migration.version.to_s)
    end

    def check_readers
      table_missing(
        :bible270_readers,
        columns: %i[id display_name email avatar_url provider uid owner_type owner_id started_on created_at updated_at],
        indexes: [
          { columns: %i[owner_type owner_id] },
          { columns: %i[provider uid], unique: true }
        ]
      )
    end

    def check_checkoffs
      table_missing(
        :bible270_checkoffs,
        columns: %i[id reader_id day track created_at updated_at],
        indexes: [{ columns: %i[reader_id] }, { columns: %i[day] }],
        foreign_keys: [{ column: :reader_id, to_table: :bible270_readers }]
      )
    end

    def check_comments
      table_missing(
        :bible270_comments,
        columns: %i[id reader_id day track body created_at updated_at],
        indexes: [{ columns: %i[reader_id] }, { columns: %i[day created_at] }],
        foreign_keys: [{ column: :reader_id, to_table: :bible270_readers }]
      )
    end

    def check_sign_in_tokens
      table_missing(
        :bible270_sign_in_tokens,
        columns: %i[id email token_digest display_name expires_at consumed_at created_at updated_at],
        indexes: [
          { columns: %i[token_digest], unique: true },
          { columns: %i[email created_at] }
        ]
      )
    end

    def check_names
      table_missing(
        :bible270_readers,
        columns: %i[first_name last_name],
        indexes: [{ columns: %i[last_name first_name] }]
      ) + table_missing(:bible270_sign_in_tokens, columns: %i[first_name last_name])
    end

    def check_approval
      table_missing(
        :bible270_comments,
        columns: %i[approved moderated_at],
        indexes: [{ columns: %i[approved day] }]
      )
    end

    def check_settings
      table_missing(
        :bible270_settings,
        columns: %i[id key value created_at updated_at],
        indexes: [{ columns: %i[key], unique: true }]
      )
    end

    def check_bible_version
      table_missing(:bible270_readers, columns: %i[bible_version])
    end

    def check_checkoff_parts
      missing = table_missing(:bible270_checkoffs, columns: %i[part])
      return missing if missing.any?

      legacy_index = missing_indexes(:bible270_checkoffs, [{ columns: %i[reader_id day track part], unique: true }])
      # Migration 24 replaces the legacy index. Only a complete replacement schema
      # is sufficient evidence that migration 9 has already been incorporated.
      return [] if legacy_index.empty? || check_plan_runs.empty?

      legacy_index
    end

    def check_remember_token
      table_missing(
        :bible270_readers,
        columns: %i[remember_token],
        indexes: [{ columns: %i[remember_token] }]
      )
    end

    def check_mention_notices
      table_missing(:bible270_readers, columns: %i[notify_on_mention])
    end

    def check_comment_parent
      table_missing(
        :bible270_comments,
        columns: %i[parent_id],
        indexes: [{ columns: %i[parent_id] }],
        foreign_keys: [{ column: :parent_id, to_table: :bible270_comments }]
      )
    end

    def check_likes
      table_missing(
        :bible270_likes,
        columns: %i[id reader_id comment_id created_at updated_at],
        indexes: [
          { columns: %i[reader_id comment_id], unique: true },
          { columns: %i[comment_id] }
        ],
        foreign_keys: [
          { column: :reader_id, to_table: :bible270_readers },
          { column: :comment_id, to_table: :bible270_comments }
        ]
      )
    end

    def check_blue_letter_bible
      return [] if connection.column_exists?(:bible270_readers, :passage_source)

      table_missing(:bible270_readers, columns: %i[blue_letter_bible])
    end

    def check_passage_source
      table_missing(:bible270_readers, columns: %i[passage_source])
    end

    def check_daily_reminders
      table_missing(
        :bible270_readers,
        columns: %i[daily_reminders daily_reminder_time last_daily_reminder_sent_on]
      )
    end

    def check_reflections_seen_at
      table_missing(:bible270_readers, columns: %i[reflections_seen_at])
    end

    def check_all_comment_notices
      table_missing(:bible270_readers, columns: %i[notify_on_all_comments])
    end

    def check_passage_source_default
      missing = table_missing(:bible270_readers, columns: %i[passage_source])
      return missing if missing.any?

      column = connection.columns(:bible270_readers).find { |candidate| candidate.name == 'passage_source' }
      column&.default == 'bible_com' ? [] : ['column bible270_readers.passage_source default bible_com']
    end

    def check_completion_dove_disabled
      table_missing(:bible270_readers, columns: %i[completion_dove_disabled])
    end

    def check_comment_body_format
      missing = table_missing(:bible270_comments, columns: %i[body_format])
      return missing if missing.any?

      column = connection.columns(:bible270_comments).find { |candidate| candidate.name == 'body_format' }
      missing = []
      missing << 'column bible270_comments.body_format default plain' unless column&.default == 'plain'
      missing << 'column bible270_comments.body_format null false' unless column && !column.null
      missing
    end

    def check_display_mode
      missing = table_missing(:bible270_readers, columns: %i[display_mode])
      return missing if missing.any?

      column = connection.columns(:bible270_readers).find { |candidate| candidate.name == 'display_mode' }
      missing << 'column bible270_readers.display_mode default system' unless column&.default == 'system'
      missing << 'column bible270_readers.display_mode null false' unless column && !column.null
      missing
    end

    def check_plan_runs
      missing = table_missing(
        :bible270_plan_runs,
        columns: %i[id current start_date archived_at created_at updated_at],
        indexes: [{ columns: %i[current], unique: true }]
      ) + table_missing(
        :bible270_participations,
        columns: %i[id reader_id plan_run_id active joined_at started_on archived_on frozen_start_date created_at updated_at],
        indexes: [
          { columns: %i[reader_id] },
          { columns: %i[plan_run_id] }
        ],
        foreign_keys: [
          { column: :reader_id, to_table: :bible270_readers, on_delete: :cascade },
          { column: :plan_run_id, to_table: :bible270_plan_runs }
        ]
      ) + table_missing(
        :bible270_checkoffs,
        columns: %i[participation_id day track part],
        indexes: [
          { columns: %i[participation_id] },
          { columns: %i[participation_id day track part], unique: true }
        ],
        foreign_keys: [{ column: :participation_id, to_table: :bible270_participations, on_delete: :cascade }]
      )
      missing += missing_participation_membership_index
      missing += missing_column_definitions(:bible270_plan_runs, current: { type: :boolean, null: true })
      missing += missing_column_definitions(
        :bible270_participations,
        reader_id: { null: false }, plan_run_id: { null: false },
        active: { type: :boolean, null: false, default: true }, joined_at: { null: false }
      )
      missing += missing_column_definitions(:bible270_checkoffs, participation_id: { null: false })
      if connection.data_source_exists?(:bible270_checkoffs) &&
         missing_indexes(:bible270_checkoffs, [{ columns: %i[reader_id day track part], unique: true }]).empty?
        missing << 'obsolete unique index bible270_checkoffs(reader_id, day, track, part)'
      end
      missing
    end

    def check_run_revert
      table_missing(:bible270_plan_runs, columns: %i[restart_snapshot reverted_at]) +
        missing_column_definitions(:bible270_plan_runs, restart_snapshot: { type: :json }, reverted_at: { type: :datetime })
    end

    def check_scripture_frames
      table_missing(:bible270_scripture_frames,
                    columns: %i[id reference text translation attribution enabled created_at updated_at],
                    indexes: [{ columns: %i[enabled] }]) +
        missing_column_definitions(:bible270_scripture_frames,
                                   reference: { null: false }, text: { type: :text, null: false },
                                   translation: { null: false, default: 'NASB95' },
                                   enabled: { type: :boolean, null: false, default: true })
    end

    def check_progress_sync
      missing_progress_sync_columns(
        :bible270_participations,
        progress_sync_generation: { type: :integer, default: 0 }
      ) + missing_progress_sync_columns(:bible270_progress_sync_links, progress_sync_link_columns) +
        missing_progress_sync_columns(:bible270_progress_sync_deliveries, progress_sync_delivery_columns) +
        progress_sync_relationships_missing + progress_sync_link_indexes_missing
    end

    def check_scripture_frame_rotation
      table_missing(:bible270_readers, columns: %i[scripture_frame_rotation]) +
        missing_column_definitions(:bible270_readers,
                                   scripture_frame_rotation: { type: :json, null: false, default: {} })
    end

    def check_plus95_enabled
      table_missing(:bible270_plan_runs, columns: %i[plus95_enabled]) +
        missing_column_definitions(:bible270_plan_runs, plus95_enabled: { type: :boolean, null: false, default: false })
    end

    def check_plus95_override
      missing = table_missing(:bible270_participations, columns: %i[plus95_override]) +
                missing_column_definitions(:bible270_participations,
                                           plus95_override: { type: :boolean, null: true, default: nil, default_function: nil })
      return missing unless missing.empty? && connection.adapter_name == 'SQLite'

      # Active Record reports both default fields as nil for some SQLite expressions.
      default = connection.select_value(<<~SQL)
        SELECT dflt_value FROM pragma_table_info('bible270_participations') WHERE name = 'plus95_override'
      SQL
      return [] if default.nil? || default.casecmp?('NULL')

      ['column bible270_participations.plus95_override default nil']
    end

    def check_personal_attempts
      table = :bible270_participations
      missing = table_missing(table, columns: %i[attempt personal_restart], indexes: [PARTICIPATION_ATTEMPT_INDEX]) +
                missing_column_definitions(table,
                                           attempt: { type: :integer, null: false, default: 1, default_function: nil },
                                           personal_restart: { type: :boolean, null: false, default: false, default_function: nil })
      if connection.data_source_exists?(table) && connection.indexes(table).any? { |index| obsolete_participation_index?(index) }
        missing << 'obsolete unique index bible270_participations(reader_id, plan_run_id)'
      end
      missing
    end

    def check_participation_schedule
      table_missing(:bible270_participations, columns: %i[schedule_key]) +
        missing_column_definitions(:bible270_participations, schedule_key: { type: :string, null: false, default: 'bible270' })
    end

    def check_comment_origin
      table_missing(:bible270_comments, columns: %i[schedule_key passage_reference_snapshot]) +
        missing_column_definitions(:bible270_comments,
                                   schedule_key: { type: :string, null: false, default: 'bible270' },
                                   passage_reference_snapshot: { type: :text, null: true, default: nil, default_function: nil })
    end

    def check_plan_run_schedule
      table_missing(:bible270_plan_runs, columns: %i[schedule_key]) +
        missing_column_definitions(:bible270_plan_runs, schedule_key: { type: :string, null: false, default: 'bible270', default_function: nil })
    end

    def check_admin
      table_missing(:bible270_readers, columns: %i[admin]) +
        missing_column_definitions(:bible270_readers, admin: { type: :boolean, null: false, default: false })
    end

    def check_all_comment_notices_default
      missing = table_missing(:bible270_readers, columns: %i[notify_on_all_comments])
      return missing if missing.any?

      column = connection.columns(:bible270_readers).find { |candidate| candidate.name == 'notify_on_all_comments' }
      default = ActiveModel::Type::Boolean.new.cast(column&.default)
      default == true ? [] : ['column bible270_readers.notify_on_all_comments default true']
    end

    # The Bible270 installer can install Active Storage for reader avatars. A
    # copied database can therefore have the same timestamp mismatch for Rails'
    # generated Active Storage migration as it has for the engine migrations.
    def check_active_storage
      table_missing(
        :active_storage_blobs,
        columns: %i[id key filename content_type metadata service_name byte_size checksum created_at],
        indexes: [{ columns: %i[key], unique: true }]
      ) + table_missing(
        :active_storage_attachments,
        columns: %i[id name record_type record_id blob_id created_at],
        indexes: [
          { columns: %i[blob_id] },
          { columns: %i[record_type record_id name blob_id], unique: true }
        ],
        foreign_keys: [{ column: :blob_id, to_table: :active_storage_blobs }]
      ) + table_missing(
        :active_storage_variant_records,
        columns: %i[id blob_id variation_digest],
        indexes: [{ columns: %i[blob_id variation_digest], unique: true }],
        foreign_keys: [{ column: :blob_id, to_table: :active_storage_blobs }]
      )
    end

  private

    attr_reader :connection, :migration_context

    def missing_participation_membership_index
      table = :bible270_participations
      return [] unless connection.data_source_exists?(table)
      return [] if missing_indexes(table, [PARTICIPATION_ATTEMPT_INDEX]).empty?

      missing_indexes(table, [{ columns: %i[reader_id plan_run_id], unique: true }])
    end

    def obsolete_participation_index?(index)
      index.name == 'idx_b270_participations_reader_run' ||
        (index.unique && index.where.nil? && index.columns.is_a?(Array) && index.columns.sort == %w[plan_run_id reader_id])
    end

    def progress_sync_link_columns
      {
        id: progress_sync_id_definition,
        participation_id: progress_sync_id_definition,
        source_generation: { type: :integer },
        destination: { type: :string },
        destination_url: { type: :string },
        remote_reader_id: progress_sync_id_definition,
        remote_participation_id: progress_sync_id_definition,
        remote_generation: { type: :integer },
        remote_name: { type: :string },
        email: { type: :string },
        plan_fingerprint: { type: :string },
        state: { type: :string, default: 'active' },
        last_synced_at: { type: :datetime, null: true },
        last_error: { type: :text, null: true },
        last_added: { type: :integer, null: true },
        last_existing: { type: :integer, null: true },
        created_at: { type: :datetime },
        updated_at: { type: :datetime }
      }
    end

    def progress_sync_delivery_columns
      {
        id: progress_sync_id_definition,
        progress_sync_link_id: progress_sync_id_definition,
        readings: { type: :json },
        attempts: { type: :integer, default: 0 },
        next_attempt_at: { type: :datetime },
        locked_until: { type: :datetime, null: true },
        claim_token: { type: :string, null: true },
        delivered_at: { type: :datetime, null: true },
        last_error: { type: :text, null: true },
        created_at: { type: :datetime },
        updated_at: { type: :datetime }
      }
    end

    def progress_sync_id_definition
      # SQLite uses 64-bit integers for both INTEGER references and bigint IDs.
      { type: :integer, limit: connection.adapter_name == 'SQLite' ? nil : 8 }
    end

    def missing_progress_sync_columns(table, definitions)
      definitions = definitions.to_h do |name, attributes|
        definition = { null: false, default: nil, default_function: nil }.merge(attributes)
        # PostgreSQL's generated primary key uses a sequence default.
        definition.delete(:default_function) if name == :id
        [name, definition]
      end
      table_missing(table, columns: definitions.keys) + missing_column_definitions(table, definitions)
    end

    def progress_sync_relationships_missing
      table_missing(
        :bible270_progress_sync_links,
        columns: [],
        indexes: [{ columns: %i[participation_id] }],
        foreign_keys: [{ column: :participation_id, to_table: :bible270_participations, primary_key: :id, on_delete: :cascade }]
      ) + table_missing(
        :bible270_progress_sync_deliveries,
        columns: [],
        indexes: [{ columns: %i[progress_sync_link_id] }, { columns: %i[delivered_at next_attempt_at locked_until] }],
        foreign_keys: [{ column: :progress_sync_link_id, to_table: :bible270_progress_sync_links, primary_key: :id, on_delete: :cascade }]
      )
    end

    def progress_sync_link_indexes_missing
      table = :bible270_progress_sync_links
      return [] unless connection.data_source_exists?(table)

      columns = %w[participation_id destination]
      indexes = connection.indexes(table)
      missing = []
      unless indexes.any? { |index| index.columns == columns && index.unique && active_destination_predicate?(index.where) }
        missing << "unique index #{table}(participation_id, destination) where state = 'active'"
      end
      if indexes.any? { |index| index.unique && index.where.nil? && index.columns.is_a?(Array) && index.columns.sort == columns.sort }
        missing << "conflicting unconditional unique index #{table}(participation_id, destination)"
      end
      missing
    end

    def active_destination_predicate?(predicate)
      operands = unwrap_index_expression(predicate.to_s.strip).split('=', -1)
      return false unless operands.length == 2

      ['state', '"state"'].include?(unwrap_index_text_operand(operands[0])) &&
        unwrap_index_text_operand(operands[1]) == "'active'"
    end

    def unwrap_index_text_operand(expression)
      loop do
        expression = unwrap_index_expression(expression.strip)
        uncast = expression.sub(%r{\s*::\s*(?:text|varchar|character\s+varying)\z}, '')
        return expression if expression == uncast

        expression = uncast
      end
    end

    # Only peel enclosing pairs, never parentheses inside an identifier/literal
    # or a broader expression. Operand matching then allows just state = 'active'.
    def unwrap_index_expression(expression)
      while expression.start_with?('(') && expression.end_with?(')')
        depth = 0
        closing = expression.each_char.with_index.find do |character, _index|
          depth += 1 if character == '('
          depth -= 1 if character == ')'
          depth.zero?
        end
        break unless closing && closing.last == expression.length - 1

        expression = expression[1...-1].strip
      end
      expression
    end

    def table_missing(table, columns:, indexes: [], foreign_keys: [])
      return ["table #{table}"] unless connection.data_source_exists?(table)

      missing_columns(table, columns) +
        missing_indexes(table, indexes) +
        missing_foreign_keys(table, foreign_keys)
    end

    def missing_columns(table, expected_columns)
      existing = connection.columns(table).map { |column| column.name.to_s }
      expected_columns.filter_map do |column|
        "column #{table}.#{column}" unless existing.include?(column.to_s)
      end
    end

    def missing_column_definitions(table, definitions)
      return [] unless connection.data_source_exists?(table)

      connection.columns(table).flat_map do |column|
        definitions.fetch(column.name.to_sym, {}).filter_map do |attribute, expected|
          actual = column.public_send(attribute)
          actual = normalize_column_default(column.type, actual, expected) if attribute == :default
          "column #{table}.#{column.name} #{attribute} #{expected}" unless actual == expected
        end
      end
    end

    def normalize_column_default(type, actual, expected)
      case type
      when :json
        return JSON.parse(actual) if actual.is_a?(String)
      when :boolean
        # A nil default must not match an empty string coerced to nil.
        return ActiveModel::Type::Boolean.new.cast(actual) unless expected.nil?
      when :integer
        return Integer(actual, 10) if actual.is_a?(String) && actual.match?(%r{\A[+-]?\d+\z})
      end
      actual
    rescue JSON::ParserError
      actual
    end

    def missing_indexes(table, expected_indexes)
      existing = connection.indexes(table)
      expected_indexes.filter_map do |expected|
        columns = expected.fetch(:columns).map(&:to_s)
        next if existing.any? { |index| matching_index?(index, columns, expected) }

        qualifier = expected[:unique] ? 'unique index' : 'index'
        description = "#{qualifier} #{table}(#{columns.join(', ')})"
        expected[:name] ? "#{description} named #{expected[:name]}" : description
      end
    end

    def matching_index?(index, columns, expected)
      index.columns == columns && index.where.nil? &&
        (!expected.key?(:unique) || index.unique == expected[:unique]) &&
        (!expected.key?(:name) || index.name == expected[:name])
    end

    def missing_foreign_keys(table, expected_foreign_keys)
      existing = connection.foreign_keys(table)
      expected_foreign_keys.filter_map do |expected|
        next if existing.any? { |foreign_key| matching_foreign_key?(foreign_key, expected) }

        description = "foreign key #{table}.#{expected[:column]} -> #{expected[:to_table]}"
        expected[:on_delete] ? "#{description} on delete #{expected[:on_delete]}" : description
      end
    end

    def matching_foreign_key?(foreign_key, expected)
      foreign_key.column.to_s == expected.fetch(:column).to_s &&
        foreign_key.to_table.to_s == expected.fetch(:to_table).to_s &&
        (!expected.key?(:primary_key) || foreign_key.primary_key.to_s == expected[:primary_key].to_s) &&
        (!expected.key?(:on_delete) || foreign_key.on_delete == expected[:on_delete])
    end
  end
end
