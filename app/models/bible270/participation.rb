# frozen_string_literal: true

module Bible270
  class Participation < ApplicationRecord
    self.table_name = 'bible270_participations'

    class ArchivedProgress < StandardError; end
    class InvalidPlanLength < ArgumentError; end
    class PersonalRestartUnavailable < StandardError; end
    class PlanChangeConfirmationRequired < StandardError; end

    DEFAULT_SCHEDULE_KEY = Schedules::DEFAULT_KEY
    SCHEDULE_KEYS = Schedules::ALL.keys.freeze
    RESTART_CHOICES = ['270', '365', *Schedules::FIXED.keys].freeze
    PLUS95_CHOICES = { 'default' => nil, '0' => false, '1' => true }.freeze

    belongs_to :reader, class_name: 'Bible270::Reader', inverse_of: :participations
    belongs_to :plan_run, class_name: 'Bible270::PlanRun', inverse_of: :participations
    has_many :checkoffs, class_name: 'Bible270::Checkoff', dependent: :destroy, inverse_of: :participation

    before_update :invalidate_progress_sync_generation

    validates :reader_id, uniqueness: { scope: %i[plan_run_id attempt] }, if: :personal_restart_available?
    validates :reader_id, uniqueness: { scope: :plan_run_id }, unless: :personal_restart_available?
    validates :joined_at, presence: true
    validates :schedule_key, inclusion: { in: SCHEDULE_KEYS }, if: -> { has_attribute?(:schedule_key) }
    validate :schedule_is_immutable, on: :update

    scope :active, -> { joins(:plan_run).where(active: true, bible270_plan_runs: { current: true }) }
    # Prefer the latest non-reverted membership, so undoing a restart restores
    # both current readers and earlier alumni. Readers who joined only reverted
    # runs can still view their latest archived progress. Keep this preloadable.
    scope :chosen, -> {
      joins(:plan_run).where(<<~SQL.squish)
        NOT EXISTS (
          SELECT 1 FROM bible270_participations newer
          INNER JOIN bible270_plan_runs newer_run ON newer_run.id = newer.plan_run_id
          WHERE newer.reader_id = bible270_participations.reader_id
            AND (
              (newer_run.reverted_at IS NULL AND bible270_plan_runs.reverted_at IS NOT NULL)
              OR (newer.plan_run_id = bible270_participations.plan_run_id AND newer.id > bible270_participations.id)
              OR (
                newer.plan_run_id > bible270_participations.plan_run_id
                AND (newer_run.reverted_at IS NULL OR bible270_plan_runs.reverted_at IS NOT NULL)
              )
            )
        )
      SQL
    }

    def self.with_plus95
      inherited = if PlanRun.column_names.include?('plus95_enabled')
                    where(plan_run_id: PlanRun.where(plus95_enabled: true).select(:id))
                  else
                    none
                  end
      extended = column_names.include?('plus95_override') ? where(plus95_override: true).or(inherited.where(plus95_override: nil)) : inherited
      extended.for_schedule(Plan)
    end

    def self.for_schedule(schedule)
      if column_names.include?('schedule_key')
        where(schedule_key: Schedules::ALL.key(schedule))
      else
        schedule == Plan ? all : none
      end
    end

    def self.schedule_for(key) = Schedules::ALL.fetch(key, Plan)

    def schedule_key = (self[:schedule_key] if has_attribute?(:schedule_key)) || DEFAULT_SCHEDULE_KEY
    def schedule = self.class.schedule_for(schedule_key)
    def mcheyne? = schedule_key == Mcheyne::KEY
    def fixed_schedule? = Schedules::FIXED.key?(schedule_key)
    def schedule_name = fixed_schedule? ? schedule::NAME : nil
    def plus95_override_available? = !fixed_schedule? && has_attribute?(:plus95_override)

    def personal_restart_available? = has_attribute?(:attempt) && has_attribute?(:personal_restart)

    def personal_restart? = personal_restart_available? && self[:personal_restart]

    def fixed_schedule_choices
      return [] unless personal_restart_available? && has_attribute?(:schedule_key) && Comment.origin_columns?

      Schedules::FIXED.values
    end

    def personal_restart_choices
      return [] unless personal_restart_available?

      choices = []
      if has_attribute?(:plus95_override)
        choices.push('270', '365')
      elsif !plan_run.plus95_enabled?
        choices << '270'
      end
      choices + fixed_schedule_choices.map { |plan| plan::KEY }
    end

    def personal_start_date
      started_on if personal_restart? || Bible270.config.allow_reader_start_date
    end

    def plan_days
      return schedule::DAYS if fixed_schedule?

      override = self[:plus95_override] if plus95_override_available?
      return plan_run.bible270_days if override.nil?

      override ? Plan::EXTENDED_DAYS : Plan::DAYS
    end

    def self.completed_runs_by_reader(reader_ids)
      history = where(reader_id: reader_ids, active: false).preload(:plan_run).to_a
      return {} if history.empty?

      days_completed = Checkoff.completed_days_by_participation(history.map(&:id))
      finished = history.select { |membership| days_completed[membership.id] == membership.plan_days }
      # The last written check-off can belong to any day, not necessarily day 270 or 365.
      timestamps = Checkoff.latest_checkoff_at_by_participation(finished.map(&:id))

      finished.each_with_object({}) do |membership, readers|
        date = Bible270.local_time(timestamps[membership.id])&.to_date
        next unless date

        runs = (readers[membership.reader_id] ||= Hash.new { |lengths, days| lengths[days] = [] })
        runs[membership.schedule_name || membership.plan_days] << date
      end
    end

    def alumni? = !active?

    def effective_start_date
      return frozen_start_date if alumni?

      personal_start_date || plan_run.effective_start_date
    end

    # Archive is idempotent: never replace an earlier alumni snapshot at restart.
    # Reader#archive! and PlanRun.restart! hold the run lock when calling this.
    def archive!(on: Bible270.today, shared_start_date: Setting.run_start_date)
      return self if alumni?

      date = personal_start_date || shared_start_date
      update!(active: false, archived_on: on, frozen_start_date: date)
      self
    end

    # Reverting a run or reactivating an alumnus must not silently restore a sync link.
    def invalidate_progress_sync_generation
      return unless has_attribute?(:progress_sync_generation) && will_save_change_to_active? && !active?

      self.progress_sync_generation += 1
    end
    private :invalidate_progress_sync_generation

    def schedule_is_immutable
      errors.add(:schedule_key, 'cannot change after the plan starts') if has_attribute?(:schedule_key) && will_save_change_to_schedule_key?
    end
    private :schedule_is_immutable

    def ensure_writable!
      unless active? && plan_run.current?
        raise ArchivedProgress, 'Archived progress is read-only; activate the reader in the current run first'
      end

      self
    end
  end
end
