# frozen_string_literal: true

module Bible270
  # A reader identity. Either self-contained (created via OmniAuth) or bridged
  # to one of the host application's users through the polymorphic :owner.
  class Reader < ApplicationRecord
    self.table_name = 'bible270_readers'

    # Keep destruction unscoped: the selected progress association intentionally
    # exposes only one run, but deleting an identity must remove every run's rows.
    has_many :all_checkoffs, class_name: 'Bible270::Checkoff', dependent: :destroy, inverse_of: :reader
    has_many :participations, class_name: 'Bible270::Participation', dependent: :destroy, inverse_of: :reader
    has_one :participation, -> { chosen }, class_name: 'Bible270::Participation'
    has_many :checkoffs, ->(reader) { where(Checkoff.arel_table[:participation_id].eq(reader.participation&.id)) },
             class_name: 'Bible270::Checkoff', inverse_of: :reader
    has_many :comments,  class_name: 'Bible270::Comment',  dependent: :destroy
    has_many :likes,     class_name: 'Bible270::Like',     dependent: :destroy, inverse_of: :reader
    belongs_to :owner, polymorphic: true, optional: true

    # Active Storage is optional: an app may have it disabled, and the engine has
    # to keep working there — readers simply can't upload, and any avatar from
    # their sign-in provider is used instead.
    AVATAR_UPLOADS = respond_to?(:has_one_attached)
    if AVATAR_UPLOADS
      has_one_attached :avatar
      has_one_attached :avatar_thumbnail
    end

    AVATAR_ASSOCIATIONS = { avatar_attachment: :blob, avatar_thumbnail_attachment: :blob }.freeze

    def self.avatar_uploads? = AVATAR_UPLOADS

    scope :with_avatar, -> {
      relation = preload(participation: :plan_run)
      avatar_uploads? ? relation.includes(AVATAR_ASSOCIATIONS) : relation
    }
    scope :active, -> { where(id: Participation.active.select(:reader_id)) }
    scope :alumni, -> { where.not(id: Participation.active.select(:reader_id)) }

    after_create :enroll_in_current_run!
    before_update :protect_archived_schedule
    after_update :sync_participation_start_date

    # Fires for every way a reader comes into existence — email sign-in, OmniAuth,
    # or a bridged host user — rather than in each controller, so no path can
    # quietly skip it. after_create_commit, so nothing is sent for a reader whose
    # transaction rolls back.
    after_create_commit :notify_of_registration

    PASSAGE_SOURCES = %w[bible_com bible_gateway blue_letter_bible].freeze
    DEFAULT_PASSAGE_SOURCE = 'bible_com'
    DISPLAY_OPTIONS = {
      'Papyrus (Light)' => 'light',
      'Meadow (Light)' => 'sage',
      'Ocean (Light)' => 'mist',
      'Cedar (Dark)' => 'dark',
      'Forest (Dark)' => 'dark_green',
      'Moonlight (Dark)' => 'dark_blue',
      'System' => 'system'
    }.freeze
    DISPLAY_MODES = DISPLAY_OPTIONS.values.freeze
    DEFAULT_DISPLAY_MODE = 'system'
    DAILY_REMINDER_TIME_FORMAT = %r{\A(?:[01]\d|2[0-3]):[0-5]\d\z}
    DAILY_REMINDER_MINUTES = %w[00 15 30 45].freeze
    DAILY_REMINDER_COLUMNS = %w[daily_reminders daily_reminder_time last_daily_reminder_sent_on].freeze
    REFLECTIONS_SEEN_COLUMN = 'reflections_seen_at'
    COMMENT_NOTIFICATION_LEVELS = %w[all personal none].freeze
    COMMENT_NOTIFICATION_COLUMNS = %w[notify_on_mention notify_on_all_comments].freeze
    COMPLETION_DOVE_COLUMN = 'completion_dove_disabled'
    MENTION_SUGGESTION_LIMIT = 5

    validates :display_name, presence: true
    validates :uid, uniqueness: { scope: :provider }, allow_nil: true
    validates :passage_source, inclusion: { in: PASSAGE_SOURCES }
    validates :display_mode, inclusion: { in: DISPLAY_MODES }, if: -> { has_attribute?(:display_mode) }
    validates :daily_reminder_time,
              format: { with: DAILY_REMINDER_TIME_FORMAT, message: 'must use 24-hour HH:MM format' },
              if: -> { self.class.daily_reminder_columns? }

    scope :daily_reminder_recipients, ->(on:) {
      active.where(daily_reminders: true)
        .where.not(email: [nil, ''])
        .where.not(id: where(last_daily_reminder_sent_on: on).select(:id))
    }

    def self.daily_reminder_columns?
      (DAILY_REMINDER_COLUMNS - column_names).empty?
    rescue ActiveRecord::StatementInvalid
      false
    end

    def self.display_mode_column?
      column_names.include?('display_mode')
    rescue ActiveRecord::StatementInvalid
      false
    end

    def effective_display_mode
      value = self[:display_mode] if has_attribute?(:display_mode)
      DISPLAY_MODES.include?(value) ? value : DEFAULT_DISPLAY_MODE
    end

    def self.valid_daily_reminder_time?(value)
      value.to_s.match?(DAILY_REMINDER_TIME_FORMAT)
    end

    def self.completed_days_by_id
      Checkoff.completed_days_by(:reader_id, Checkoff.within_run_schedule.where(participation_id: Participation.chosen.select(:id)))
    end

    # A day is completed when its final required checkoff is created, so MAX(created_at)
    # is the completion moment. Keep reader_id as a deterministic tie-breaker.
    def self.completers_for(day, schedule: Plan)
      required = schedule.total_parts(day)
      return [] if required.zero?

      memberships = Participation.active.for_schedule(schedule)
      reader_ids = Checkoff.within_run_schedule.where(day: day, participation_id: memberships.select(:id))
        .group(:reader_id)
        .having('COUNT(*) >= ?', required)
        .order(Checkoff.arel_table[:created_at].maximum.asc, :reader_id)
        .pluck(:reader_id)
      readers_by_id = with_avatar.where(id: reader_ids).index_by(&:id)
      reader_ids.filter_map { |reader_id| readers_by_id[reader_id] }
    end

    def self.reflections_seen_column?
      column_names.include?(REFLECTIONS_SEEN_COLUMN)
    rescue ActiveRecord::StatementInvalid
      false
    end

    def mark_reflections_seen!(at)
      return false unless self.class.reflections_seen_column?

      update_column(:reflections_seen_at, at)
      true
    rescue ActiveRecord::StatementInvalid
      false
    end

    def daily_reminder_due_at?(local_time)
      return false unless self.class.daily_reminder_columns?
      return false unless daily_reminders?
      return false unless self.class.valid_daily_reminder_time?(daily_reminder_time)
      return false unless local_time.respond_to?(:hour) && local_time.respond_to?(:min)

      hour, minute = daily_reminder_time.split(':').map(&:to_i)
      (local_time.hour * 60) + local_time.min >= (hour * 60) + minute
    rescue StandardError
      false
    end

    # Build/refresh a reader from an OmniAuth auth hash. Tolerant of the various
    # shapes strategies return (OmniAuth::AuthHash, plain Hash, missing info).
    def self.from_omniauth(auth)
      provider = dig_auth(auth, :provider).to_s
      uid      = dig_auth(auth, :uid).to_s
      return nil if provider.empty? || uid.empty?

      info = dig_auth(auth, :info) || {}
      name = first_present(dig_auth(info, :name), dig_auth(info, :nickname),
                           dig_auth(info, :first_name), dig_auth(info, :email))

      reader = find_or_initialize_by(provider: provider, uid: uid)
      reader.display_name = first_present(name, reader.display_name, 'Reader')
      email = dig_auth(info, :email)
      image = first_present(dig_auth(info, :image), dig_auth(info, :avatar_url))
      reader.email      = email if email.present?
      reader.avatar_url = image if image.present?
      assign_names_from(reader, info)
      reader.save
      reader
    end

    # Providers hand back one display name far more often than two fields, so the
    # name is split when they do not. Without this an OmniAuth reader had no
    # first_name — which made the greeting read "Welcome ." and, more seriously,
    # made them unmentionable: Reader.mentioned_in only considers readers who have
    # one.
    #
    # Only filled in when empty, so a reader who has since corrected their name on
    # their profile does not have it overwritten at every sign-in.
    def self.assign_names_from(reader, info)
      return if reader.first_name.present?

      given = dig_auth(info, :first_name)
      family = dig_auth(info, :last_name)

      if given.present?
        reader.first_name = given
        reader.last_name = family
        return
      end

      split = Names.split_display_name(reader.display_name)
      reader.first_name = split ? split[:first_name] : reader.display_name.to_s.split.first
      reader.last_name = split ? split[:last_name] : nil
    end
    private_class_method :assign_names_from

    # Find or create the reader behind a verified email address. Uses the same
    # provider/uid identity columns as OmniAuth, with provider "email", so an
    # email reader is indistinguishable from any other downstream.
    # Used when enrolment is closed: an existing reader may still sign in, a new
    # one may not be created.
    def self.email_reader_exists?(email)
      address = EmailSignIn.normalize_email(email)
      return false if address.nil?

      exists?(provider: 'email', uid: address)
    end

    def self.omniauth_reader_exists?(provider, uid)
      return false if provider.blank? || uid.blank?

      exists?(provider: provider.to_s, uid: uid.to_s)
    end

    def self.from_email(email, first_name: nil, last_name: nil, display_name: nil)
      address = EmailSignIn.normalize_email(email)
      return nil if address.nil?

      reader = find_or_initialize_by(provider: 'email', uid: address)
      reader.first_name = first_name.to_s.strip if first_name.present?
      reader.last_name  = last_name.to_s.strip  if last_name.present?
      reader.display_name = first_present(reader.full_name, display_name, reader.display_name,
                                          EmailSignIn.display_name_from(address), 'Reader')
      reader.email = address
      reader.save
      reader
    end

    def self.dig_auth(obj, key)
      return nil if obj.nil?

      if obj.respond_to?(:[])
        obj[key] || (obj[key.to_s] if key.is_a?(Symbol))
      elsif obj.respond_to?(key)
        obj.public_send(key)
      end
    rescue StandardError
      nil
    end
    private_class_method :dig_auth

    def self.first_present(*values)
      values.compact.find { |v| v.to_s.strip != '' }
    end
    private_class_method :first_present

    # Find or create a reader bridged to a host user (or any model).
    def self.for_owner(owner, display_name:, email: nil, avatar_url: nil)
      reader = find_or_initialize_by(owner: owner)
      reader.display_name = display_name.presence || reader.display_name || 'Reader'
      reader.email      ||= email
      reader.avatar_url ||= avatar_url
      reader.save!
      reader
    end

    def full_name
      [first_name, last_name].map { |n| n.to_s.strip }.reject(&:empty?).join(' ').presence
    end

    # Shorter than the full name, for lists where a surname is more than needed.
    # Falls back to the display name for readers who arrived with only one.
    def first_with_last_initial
      return display_name if first_name.blank?

      Names.first_with_last_initial(first_name, last_name).presence || display_name
    end

    # The translation this reader reads in. Null means "whatever the site default
    # is", so changing config.bible_version moves everyone who hasn't chosen.
    def effective_bible_version
      Translations.resolve(bible_version)
    end

    def bible_version_label
      Translations.label(effective_bible_version)
    end

    def update_bible_version(code)
      return false unless Translations.valid?(code)

      update(bible_version: Translations.normalize(code))
    end

    def update_passage_source(source)
      source = source.to_s
      return false unless PASSAGE_SOURCES.include?(source)

      update(passage_source: source)
    end

    def bible_gateway? = passage_source == 'bible_gateway'
    def blue_letter_bible? = passage_source == 'blue_letter_bible'
    def bible_com? = passage_source == 'bible_com'

    # Readers are listed by first name, matching how they are shown — the display
    # name is "First Last", so sorting on it needs only case folding. Surname
    # order was inconsistent with the community page and read oddly next to names
    # displayed first-name-first.
    def sort_name
      display_name.to_s.strip.downcase
    end

    # ---- mentions ----------------------------------------------------------

    # Older copied databases may briefly lack preference columns while their
    # migrations are being reconciled. Preserve the historical opted-in behavior
    # until the original column is available rather than breaking reflection delivery.
    def wants_comment_notifications?
      wants_all_comment_notifications? || !has_attribute?(:notify_on_mention) || self[:notify_on_mention] != false
    end

    def wants_all_comment_notifications?
      has_attribute?(:notify_on_all_comments) && self[:notify_on_all_comments] == true
    end

    def comment_notification_level
      return 'all' if wants_all_comment_notifications?

      wants_comment_notifications? ? 'personal' : 'none'
    end

    def update_comment_notification_level!(level)
      raise ArgumentError, 'unknown reflection email preference' unless COMMENT_NOTIFICATION_LEVELS.include?(level)

      update!(notify_on_mention: level != 'none', notify_on_all_comments: level == 'all')
    end

    def self.comment_notification_columns?
      return true if (COMMENT_NOTIFICATION_COLUMNS - column_names).empty?

      # A migration commonly runs in a one-off process while the web process keeps
      # its old schema cache. Refresh once before reporting that the migration is
      # still pending, so the controls appear without requiring an application restart.
      reset_column_information
      (COMMENT_NOTIFICATION_COLUMNS - column_names).empty?
    rescue ActiveRecord::StatementInvalid
      false
    end

    def self.all_comment_notification_recipients
      return none unless comment_notification_columns?

      active.where(notify_on_all_comments: true).where.not(email: [nil, ''])
    end

    def self.completion_dove_column?
      return true if column_names.include?(COMPLETION_DOVE_COLUMN)

      reset_column_information
      column_names.include?(COMPLETION_DOVE_COLUMN)
    rescue ActiveRecord::StatementInvalid
      false
    end

    # Keep day completion usable while an upgraded host is waiting to run the
    # preference migration. Historically the dove was enabled, so a missing
    # column preserves that behavior.
    def completion_dove_disabled?
      has_attribute?(COMPLETION_DOVE_COLUMN) && self[COMPLETION_DOVE_COLUMN] == true
    end

    # Small, deterministic suggestions for the reflection composer. Full-handle
    # collisions are omitted because the server must never guess which reader a
    # mention intended.
    def self.mention_suggestions(query, except: nil)
      needle = Mentions.normalize(query.to_s.first(61))
      candidates = where.not(first_name: [nil, '']).where.not(last_name: [nil, ''])
      candidates = candidates.where.not(id: except.id) if except
      unique = candidates.to_a.group_by { |reader| canonical_mention_handle(reader) }
        .select { |handle, readers| handle.present? && readers.one? }

      ranked = unique.filter_map do |handle, readers|
        reader = readers.first
        surname = Mentions.normalize(reader.last_name)
        rank = if needle.empty? || handle.start_with?(needle)
                 0
               elsif surname.start_with?(needle)
                 1
               end
        next unless rank

        [{ name: reader.display_name, handle: "@#{handle}" }, rank, handle, reader.id]
      end
      ranked.sort_by { |_, rank, handle, id| [rank, handle, id] }
        .first(MENTION_SUGGESTION_LIMIT)
        .map(&:first)
    end

    def self.canonical_mention_handle(reader)
      Mentions.handles_for(reader.first_name, reader.last_name).last
    end

    # The readers a piece of text mentions. A handle matching more than one reader
    # resolves to nobody: mailing the wrong person is worse than mailing none, and
    # the writer sees the mention left unlinked.
    def self.mentioned_in(text)
      handles = Mentions.extract(text)
      return [] if handles.empty?

      candidates = where.not(first_name: [nil, '']).to_a
      handles.filter_map do |handle|
        matches = candidates.select { |reader| reader.answers_to?(handle) }
        matches.first if matches.one?
      end.uniq
    end

    def answers_to?(handle)
      Mentions.handles_for(first_name, last_name).include?(handle)
    end

    # ---- staying signed in -------------------------------------------------

    # Generated on first use rather than at sign-up, so readers who never stay
    # signed in never carry one.
    def remember_token!
      return remember_token if remember_token.present?

      token = SecureRandom.urlsafe_base64(32)
      update_column(:remember_token, token)
      token
    end

    # Rotating the token invalidates every device at once.
    def forget!
      update_column(:remember_token, nil)
      true
    end

    def self.from_remember_cookie(reader_id, token)
      return nil if reader_id.blank? || token.blank?

      reader = find_by(id: reader_id)
      return nil if reader.nil? || reader.remember_token.blank?

      # Constant-time comparison: the token is a credential.
      return nil unless ActiveSupport::SecurityUtils.secure_compare(reader.remember_token, token.to_s)

      reader
    end

    def avatar_uploaded?
      self.class.avatar_uploads? && avatar.attached?
    end

    def avatar_optimized?
      avatar_uploaded? && avatar_thumbnail.attached? &&
        avatar_thumbnail.blob.metadata['bible270_avatar_source_id'] == avatar.blob.id &&
        avatar_thumbnail.blob.metadata['bible270_avatar_version'] == AvatarOptimizer::VERSION
    end

    def display_avatar
      avatar_optimized? ? avatar_thumbnail : avatar
    end

    # Returns false and sets an error when the upload isn't acceptable.
    def attach_avatar(upload)
      return false unless self.class.avatar_uploads?

      AvatarImages.update!(self, {}, upload: upload)
      true
    rescue AvatarOptimizer::Error, AvatarImages::Error => e
      errors.add(:avatar, e.message)
      false
    end

    def remove_avatar!
      AvatarImages.remove!(self)
      true
    end

    def initials
      display_name.to_s.split(%r{\s+}).first(2).map { |w| w[0] }.join.upcase.presence || '?'
    end

    def alumni?
      participation.nil? || participation.alumni? || !participation.plan_run.current?
    end

    # Used by admin membership changes and new-run admin enrollment, never by
    # sign-in or comments. A new run clears the personal date; a same-run return retains its own date
    # and checkoffs. Historical calendars live on the archived participation.
    def activate!
      run = PlanRun.current
      run.with_lock do
        raise PlanRun::StaleRun, 'The current run changed; retry activation' unless run.current?

        with_lock do
          membership = participations.where(plan_run_id: run.id).order(id: :desc).first
          if membership
            update_columns(started_on: membership.started_on)
            membership.update!(active: true, archived_on: nil, frozen_start_date: nil)
          else
            update_columns(started_on: nil)
            create_run_participation!(run, joined_at: Time.current)
          end
        end
      end
      reload_progress
      participation
    end

    def archive!
      run = PlanRun.current
      run.with_lock do
        with_lock { participation&.archive! }
      end
      reload_progress
      participation
    end

    def restart_personal_plan!(choice, expected_participation_id:)
      raise Participation::InvalidPlanLength unless Participation::RESTART_CHOICES.include?(choice)

      membership = with_current_participation_lock(expected_participation_id) do |previous|
        restart_attempt!(previous, choice, plus95_override: choice == '365')
      end
      reload_progress
      membership
    end

    def update_plan_length!(choice, expected_participation_id:, confirmed: false)
      override = Participation::PLUS95_CHOICES.fetch(choice) { raise Participation::InvalidPlanLength unless Schedules::FIXED.key?(choice) }
      membership = with_current_participation_lock(expected_participation_id) do |previous|
        target_key = schedule_key_for_choice(choice, previous.plan_run)
        if target_key == previous.schedule_key
          save_plus95_override!(previous, override) unless previous.fixed_schedule?
          previous
        else
          switch_schedule!(previous, target_key, override: override, confirmed: confirmed)
        end
      end
      reload_progress
      membership
    end

    def update_plus95_override!(choice, expected_participation_id:)
      override = Participation::PLUS95_CHOICES.fetch(choice) { raise Participation::InvalidPlanLength }
      with_current_participation_lock(expected_participation_id) do |membership|
        save_plus95_override!(membership, override)
        membership.plan_days
      end
    end

    def schedule_key_for_choice(choice, run)
      return run.schedule_key if choice == 'default'

      Schedules::FIXED.key?(choice) ? choice : Schedules::DEFAULT_KEY
    end

    def save_plus95_override!(membership, override)
      raise Participation::InvalidPlanLength if membership.fixed_schedule?
      raise PlanRun::Plus95Unavailable unless membership.plus95_override_available?

      membership.update!(plus95_override: override)
    end

    def switch_schedule!(previous, target_key, override:, confirmed:)
      choice = target_key
      if target_key == Schedules::DEFAULT_KEY
        extended = override.nil? ? previous.plan_run.plus95_enabled? : override
        choice = extended ? '365' : '270'
      end
      raise Participation::PersonalRestartUnavailable unless previous.personal_restart_choices.include?(choice)
      raise Participation::PlanChangeConfirmationRequired unless confirmed

      restart_attempt!(previous, choice, plus95_override: override)
    end

    def restart_attempt!(previous, choice, plus95_override:)
      raise Participation::PersonalRestartUnavailable unless previous.personal_restart_choices.include?(choice)

      today = Bible270.today
      # Freeze the old length before the shared default can change.
      previous.plus95_override = previous.plan_days == Plan::EXTENDED_DAYS if previous.plus95_override_available?
      previous.archive!(on: today)
      update_columns(started_on: today)
      attributes = { plan_run: previous.plan_run, joined_at: Time.current, started_on: today,
                     attempt: previous.attempt + 1, personal_restart: true }
      if Schedules::FIXED.key?(choice)
        attributes[:schedule_key] = choice
      elsif previous.has_attribute?(:plus95_override)
        attributes[:plus95_override] = plus95_override
      end
      participations.create!(attributes)
    end
    private :schedule_key_for_choice, :save_plus95_override!, :switch_schedule!, :restart_attempt!

    def with_current_participation_lock(expected_participation_id)
      run = PlanRun.current
      run.with_lock do
        raise PlanRun::StaleRun unless run.current?

        # Use the run-then-reader lock order of check-offs and restart.
        with_lock do
          membership = participation
          raise Participation::ArchivedProgress unless membership&.active? && membership.plan_run_id == run.id
          raise PlanRun::StaleRun unless expected_participation_id.to_s == membership.id.to_s

          membership.plan_run = run
          yield membership
        end
      end
    end
    private :with_current_participation_lock

    def ensure_progress_writable!
      membership = participation
      raise Participation::ArchivedProgress, 'Reader has no participation' unless membership

      # Recheck persisted state even when this Reader predates an admin restart.
      membership.reload
      membership.association(:plan_run).reset
      membership.ensure_writable!
    end

    def enroll_in_current_run!
      # A restart may win between selection and locking. Retry within this new
      # reader's creation, rather than failing a sign-in whose token was consumed.
      3.times do
        run = PlanRun.current
        membership = run.with_lock do
          next unless run.current?

          create_run_participation!(run, joined_at: created_at, started_on: started_on)
        end
        return membership if membership
      end
      raise PlanRun::StaleRun, 'The current run kept changing during enrollment; retry sign-in'
    end

    def create_run_participation!(run, **dates)
      dates[:schedule_key] = run.schedule_key if run.fixed_schedule?
      participations.create!(plan_run: run, **dates)
    end

    def with_writable_progress
      membership = participation
      raise Participation::ArchivedProgress, 'Reader has no participation' unless membership

      membership.plan_run.with_lock do
        ensure_progress_writable!
        yield
      end
    end

    def protect_archived_schedule
      # save's outer transaction retains this row lock through the reader update
      # and sync_participation_start_date, even after with_writable_progress returns.
      with_writable_progress { true } if will_save_change_to_started_on?
    end

    def sync_participation_start_date
      participation.update!(started_on: started_on) if saved_change_to_started_on?
    end
    private :enroll_in_current_run!, :create_run_participation!, :protect_archived_schedule, :sync_participation_start_date, :with_writable_progress

    def schedule_key = participation&.schedule_key || Participation::DEFAULT_SCHEDULE_KEY
    def schedule = participation&.schedule || Plan
    def mcheyne? = schedule_key == Mcheyne::KEY
    def fixed_schedule? = participation&.fixed_schedule? || false
    def schedule_name = participation&.schedule_name
    def plan_days = participation&.plan_days || Plan::DAYS

    def valid_plan_day?(day) = Plan.valid_day?(day, days: plan_days)

    # {day => number of parts checked off}
    def checked_counts
      @checked_counts ||= checkoffs.within_run_schedule.where(day: 1..plan_days).group(:day).count
    end

    # Tracks ticked on a day, counted from the single grouped query in
    # checked_counts. Use this rather than read_tracks_for when rendering a grid:
    # read_tracks_for costs a query per day, which is 270 of them per page.
    def checked_count(day)
      checked_counts[day].to_i
    end

    def day_status(day)
      done = checked_count(day)
      return :none if done.zero?

      done >= schedule.total_parts(day) ? :complete : :partial
    end

    def partial_days
      checked_counts.keys.select { |day| day_status(day) == :partial }.sort
    end

    def remaining_parts_for(day)
      return [] unless valid_plan_day?(day)

      missing_parts_on(day).map do |track, part|
        { track: track, part: part, reference: schedule.parts_for(day, track).fetch(part) }
      end
    end

    def read_tracks_for(day)
      return [] unless valid_plan_day?(day)

      checkoffs.where(day: day).pluck(:track).uniq
    end

    # Which chapters of a track the reader has ticked on this day.
    def read_parts_for(day, track)
      return [] unless valid_plan_day?(day)

      checkoffs.where(day: day, track: track.to_s, part: 0...schedule.part_count(day, track)).pluck(:part)
    end

    def read?(day, track, part = nil)
      return read_parts_for(day, track).include?(part) if part

      # No part given: the track counts as read only when every chapter is.
      required = schedule.part_count(day, track)
      required.positive? && read_parts_for(day, track).size >= required
    end

    def track_partially_read?(day, track)
      done = read_parts_for(day, track).size
      done.positive? && done < schedule.part_count(day, track)
    end

    def day_complete?(day)
      n = checked_counts[day].to_i
      n.positive? && n >= schedule.total_parts(day)
    end

    def days_completed
      checked_counts.count { |day, n| n >= schedule.total_parts(day) }
    end

    # Days on which this track is *finished*. Counting rows would count chapters
    # now that an Old Testament reading has one per chapter.
    def days_read_in(track)
      checkoffs.within_run_schedule.where(track: track.to_s, day: 1..plan_days).group(:day).count
        .count { |day, done| done >= schedule.part_count(day, track) }
    end

    def completion_percent
      (days_completed.fdiv(plan_days) * 100).round
    end

    # First day not yet fully complete (where the reader "is").
    def current_day
      days = plan_days
      (1..days).find { |d| !day_complete?(d) } || days
    end

    # Day number implied by the calendar, if a start date is set.
    # Set the name shown beside this reader's reflections. Returns false when
    # either half is missing, so callers can re-render with a message.
    def update_names(first, last)
      names = Names.normalize(first, last)
      return false if names.nil?

      update(**names)
    end

    # Fill first/last from the display name where we only have one string, e.g.
    # a reader who arrived through OmniAuth.
    def suggested_names
      return { first_name: first_name, last_name: last_name } if full_name

      Names.split_display_name(display_name) || { first_name: display_name, last_name: nil }
    end

    # ---- administrative adjustments --------------------------------------

    # Tick every track that has content on this day.
    def mark_day_complete!(day)
      return false unless Plan.valid_day?(day, days: Plan::EXTENDED_DAYS)

      applied = with_writable_progress do
        next false unless valid_plan_day?(day)

        # Read first rather than rescuing RecordNotUnique: model uniqueness
        # validation can reject duplicates before they reach the database.
        missing = missing_parts_on(day)
        insert_checkoffs(day, missing) if missing.any?
        true
      end
      reload_progress
      applied
    end

    # [[track, part], ...] not yet ticked on this day.
    def missing_parts_on(day)
      wanted = schedule.present_tracks(day).flat_map do |track|
        Array.new(schedule.part_count(day, track)) { |part| [track, part] }
      end
      have = checkoffs.where(day: day).pluck(:track, :part)

      wanted - have
    end

    def insert_checkoffs(day, pairs)
      now = Time.current
      Checkoff.insert_all(
        pairs.map do |track, part|
          { reader_id: id, participation_id: participation.id, day: day, track: track, part: part,
            created_at: now, updated_at: now }
        end
      )
      ProgressSync.capture(participation, pairs.map { |track, part| [day, track, part] })
    end

    def clear_day!(day)
      return false unless Plan.valid_day?(day, days: Plan::EXTENDED_DAYS)

      applied = with_writable_progress do
        next false unless valid_plan_day?(day)

        checkoffs.where(day: day).destroy_all
        true
      end
      reload_progress
      applied
    end

    def toggle_day!(day)
      day_complete?(day) ? clear_day!(day) : mark_day_complete!(day)
    end

    # Mark everything up to and including `day` complete, and clear anything after.
    def mark_through!(day)
      day = day.to_i
      return false unless day.between?(0, Plan::EXTENDED_DAYS)

      applied = with_writable_progress do
        last = plan_days
        next false if day > last

        # Leave hidden Plus95 progress intact while the extension is disabled.
        checkoffs.where(day: (day + 1)..last).delete_all
        (1..day).each { |d| mark_day_complete!(d) }
        true
      end
      reload_progress
      applied
    end

    # Put this reader on `day` as of `on` — i.e. back-date the start so that the
    # given date lands on the given day of the plan.
    def restart_on!(day:, on: Bible270.today)
      day = day.to_i
      return false unless Plan.valid_day?(day, days: Plan::EXTENDED_DAYS)

      with_writable_progress do
        valid_plan_day?(day) && update!(started_on: Plan.to_date(on) - (day - 1))
      end
    end

    # Delivery problems must never stop someone joining, so this logs rather than
    # raises. Registration happens mid-request, hence the deliver_later option.
    def notify_of_registration
      recipients = Bible270.config.registration_notice_recipients
      return if recipients.empty?

      notice = NoticeMailer.new_reader(reader_id: id, recipients: recipients)
      if Bible270.config.registration_notice_deliver_later
        notice.deliver_later
      else
        notice.deliver_now
      end
    rescue StandardError => e
      Rails.logger.error("[bible270] could not send the registration notice for #{id}: #{e.class}: #{e.message}")
    end
    # Private, but declared this way rather than with a `private` section: methods
    # defined below here are called from controllers and views.
    private :notify_of_registration
    private :missing_parts_on, :insert_checkoffs

    def reload_progress
      @checked_counts = nil
      association(:participation).reset
      association(:participations).reset
      association(:checkoffs).reset
      # The association scope binds the selected membership ID; a revert can
      # select an older membership on this same Reader instance.
      association(:checkoffs).reset_scope
      self
    end

    # ---- start date / calendar ------------------------------------------

    # The start date that actually governs this reader. A reader's own
    # started_on wins when per-reader dates are allowed; otherwise (or if they
    # haven't got one) the current run's shared date applies. Alumni instead use
    # their immutable participation snapshot, including an explicitly undated one.
    def effective_start_date
      membership = participation
      return membership.frozen_start_date if membership&.alumni?

      # The selected run's snapshot remains authoritative after a revert, even
      # when this Reader instance still holds the newer run's personal date.
      personal_date = membership ? membership.personal_start_date : (started_on if Bible270.config.allow_reader_start_date)
      personal_date || Setting.run_start_date
    end

    # Calendar status and consistency stop moving on the archive date.
    def progress_today
      participation&.archived_on || Bible270.today
    end

    def dated?
      effective_start_date.present?
    end

    # Whether this reader is following a personal date or the shared cohort one.
    def own_start_date?
      participation ? participation.personal_start_date.present? : (Bible270.config.allow_reader_start_date && started_on.present?)
    end

    # The plan day that today corresponds to (clamped into range), or nil when undated.
    def calendar_day
      Plan.day_for(progress_today, effective_start_date, days: plan_days)
    end

    def progress_status(completed_days: days_completed)
      today = calendar_day
      return 'undated' unless today

      difference = completed_days - today
      return 'on track' if difference.zero?

      amount = difference.abs
      "#{amount} #{amount == 1 ? 'day' : 'days'} #{difference.positive? ? 'ahead' : 'behind'}"
    end

    # Raw, unclamped — lets callers distinguish "not started yet" / "finished".
    # The plan day that today actually is, or nil when today falls outside the
    # plan's window. calendar_day clamps, so before the start date it reports day
    # 1 — which made day 1 claim to be "today" for anyone whose plan hadn't begun.
    def today_day
      return nil if alumni?

      raw = raw_calendar_day
      return nil if raw.nil?

      valid_plan_day?(raw) ? raw : nil
    end

    def today?(day)
      today_day == day
    end

    def raw_calendar_day
      Plan.day_for(progress_today, effective_start_date, clamp: false)
    end

    def not_started_yet?
      Plan.before_start?(progress_today, effective_start_date)
    end

    def past_end_date?
      Plan.after_end?(progress_today, effective_start_date, days: plan_days)
    end

    def plan_end_date
      Plan.end_date_for(effective_start_date, days: plan_days)
    end

    def date_for_day(day)
      Plan.date_for(day, effective_start_date, days: plan_days)
    end

    # How many days behind (positive) or ahead (negative) of the calendar the
    # reader's actual progress is. Nil when undated.
    def days_off_pace
      today = calendar_day
      return nil unless today

      today - days_completed
    end

    # Set or change this reader's own start date. Accepts a Date or a string.
    def start_date=(value)
      self.started_on = Plan.to_date(value)
    end

    def start_date
      started_on
    end

    # Set an individual start date for administrative use. This remains ungated
    # so an administrator can prepare or preserve a personal calendar even when
    # config.allow_reader_start_date currently makes the community date authoritative.
    # Returns false only when the value isn't a date.
    def set_start_date!(value)
      date = Plan.to_date(value)
      return false if date.nil?

      update!(started_on: date)
    end

    # Called when a reader first participates. Only stamps a personal start date
    # when per-reader dates are enabled and a shared date isn't already in force.
    def ensure_started!
      return if alumni?
      return unless Bible270.config.allow_reader_start_date
      return if started_on.present?
      return if Setting.run_start_date.present?

      update!(started_on: Bible270.today)
    end
  end
end
