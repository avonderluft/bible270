# frozen_string_literal: true

module Bible270
  # A publicly visible reflection attached to a plan day (optionally a track).
  class Comment < ApplicationRecord
    # One heart for both states. An unliked one is the same emoji shown grey by
    # CSS, so it cannot drift in size from a real like, and hovering it previews
    # exactly what clicking will produce.
    #
    # The white heart this replaced was legible on white but nearly invisible on
    # the paper background; an outline glyph like U+2661 is drawn by the font
    # rather than the emoji set and needs hand-tuning to match.
    HEART = '❤️'
    BODY_FORMAT_COLUMN = 'body_format'
    BODY_FORMATS = CommentFormatter::FORMATS
    LEGACY_SCHEDULE_KEY = Participation::DEFAULT_SCHEDULE_KEY
    SCHEDULE_KEYS = Participation::SCHEDULE_KEYS
    ThreadPage = Struct.new(:threads, :activity_by_id, :page, :pages, :total, keyword_init: true)

    self.table_name = 'bible270_comments'

    belongs_to :reader, class_name: 'Bible270::Reader'

    # One level of replies. dependent: :destroy, because a reply to a deleted
    # reflection has nothing left to answer.
    belongs_to :parent, class_name: 'Bible270::Comment', optional: true
    has_many :replies, class_name: 'Bible270::Comment', foreign_key: :parent_id,
                       dependent: :destroy, inverse_of: :parent
    has_many :likes, class_name: 'Bible270::Like', dependent: :destroy, inverse_of: :comment

    validates :day, inclusion: { in: 1..Plan::EXTENDED_DAYS }
    validate :origin_is_available, on: :create
    validates :body, presence: true, length: { maximum: 4000 }
    validates :body_format, inclusion: { in: BODY_FORMATS }, if: :body_format_column?
    # A reflection can be about one track or about the whole day. The form's
    # "The whole day" option submits an empty string, so normalise it to NULL
    # before validating — allow_nil alone rejects "" with
    # "Track is not included in the list".
    before_validation :capture_origin, on: :create
    before_validation :normalize_track

    validates :track, inclusion: { in: ->(comment) { comment.origin_readings.keys } }, allow_blank: true
    validate :valid_reply_parent, if: -> { will_save_change_to_parent_id? || will_save_change_to_day? }

    # Fires once the reflection is really saved, so nothing is sent for one whose
    # transaction rolls back. Replies notify their parent author directly; explicit
    # mentions notify everyone else named in the body.
    after_create_commit :notify_comment_readers
    # Only the people newly named: editing a reflection five times must not mail
    # the same reader five times or repeat the original reply notice.
    after_update_commit :notify_newly_mentioned_readers

    # Reflections are shared across runs, regardless of the viewer's plan length.
    scope :approved, -> { where(approved: true) }
    scope :hidden,   -> { where(approved: false) }
    scope :publicly_visible, -> {
      approved.where(parent_id: nil).or(approved.where(parent_id: unscoped.approved.where(parent_id: nil).select(:id)))
    }
    scope :for_schedule, ->(key) {
      if column_names.include?('schedule_key')
        where(schedule_key: key)
      elsif key == LEGACY_SCHEDULE_KEY
        all
      else
        none
      end
    }
    # Only the reflections themselves: replies are rendered under their parent, so
    # listing them again at the top level would show each twice.
    scope :for_day, ->(d) { approved.where(day: d, parent_id: nil).order(created_at: :asc) }
    scope :with_reader_avatars, -> {
      Reader.avatar_uploads? ? includes(reader: Reader::AVATAR_ASSOCIATIONS) : includes(:reader)
    }
    scope :with_thread_details, -> {
      reply_reader = Reader.avatar_uploads? ? { reader: Reader::AVATAR_ASSOCIATIONS } : :reader
      with_reader_avatars.includes({ likes: :reader }, { replies: [reply_reader, { likes: :reader }] })
    }
    scope :threads_for_day, ->(d) { for_day(d).with_thread_details }
    scope :recent, -> { publicly_visible.order(created_at: :desc) }

    def self.origin_columns?
      (%w[schedule_key passage_reference_snapshot] - column_names).empty?
    end

    def self.schedule_for(key) = Participation.schedule_for(key)

    def self.plan_label(key, day)
      schedule = schedule_for(key)
      return schedule::NAME unless schedule == Plan

      day > Plan::DAYS ? 'Bible 270 +95' : 'Bible 270'
    end

    def self.body_format_column?
      column_names.include?(BODY_FORMAT_COLUMN)
    rescue ActiveRecord::StatementInvalid
      false
    end

    def self.new_for_composer(attributes = {})
      attributes = attributes.merge(BODY_FORMAT_COLUMN => CommentFormatter::MARKDOWN) if body_format_column?
      new(attributes)
    end

    def body_format_column? = self.class.body_format_column?

    def origin_schedule_key
      if new_record?
        parent&.origin_schedule_key || reader&.participation&.schedule_key ||
          PlanRun.find_by(current: true)&.schedule_key || LEGACY_SCHEDULE_KEY
      else
        (self[:schedule_key] if has_attribute?(:schedule_key)) || LEGACY_SCHEDULE_KEY
      end
    end

    def origin_schedule = self.class.schedule_for(origin_schedule_key)
    def origin_plan_label = self.class.plan_label(origin_schedule_key, day)
    def origin_track_label = origin_schedule.track_info(track)&.fetch(:label)

    # Fixed schedules always carry their key; the old Bible 270 URLs are still useful
    # when the destination is known to browse Bible 270 (including +95).
    def discussion_route_options(viewer_schedule_key: nil)
      return {} if origin_schedule_key == LEGACY_SCHEDULE_KEY && viewer_schedule_key == LEGACY_SCHEDULE_KEY

      { reflection_plan: origin_schedule_key }
    end

    # The snapshot keeps all tracks for this day so changing the reflection's
    # track cannot silently switch it to a later edition of the schedule.
    def origin_readings
      snapshot = self[:passage_reference_snapshot] if has_attribute?(:passage_reference_snapshot)
      return JSON.parse(snapshot) if snapshot.present?
      return parent.origin_readings if new_record? && parent
      return track.present? ? { track => [] } : {} if original_passages_unavailable?

      scheduled_origin_readings
    end

    # The older +95 calendar used different passages. Its days and tracks do
    # not identify the original passages unless the track came with the new split.
    def original_passages_unavailable?
      persisted? && origin_schedule_key == LEGACY_SCHEDULE_KEY && day > Plan::DAYS && !%w[ga ep].include?(track) &&
        (!has_attribute?(:passage_reference_snapshot) || self[:passage_reference_snapshot].blank?)
    end

    def origin_references
      readings = origin_readings
      track.present? ? readings.fetch(track, []) : readings.values.flatten
    end

    def origin_track_options
      [['The whole day', '']] + origin_readings.keys.map do |key|
        [origin_schedule.track_info(key)&.fetch(:label) || key, key]
      end
    end

    def rendered_body_format
      body_format_column? ? body_format.presence || CommentFormatter::PLAIN : CommentFormatter::PLAIN
    end

    # One page of top-level reflections ordered by the newest activity in each
    # conversation. Loading only IDs and timestamps keeps older archives cheap to
    # sort, while the displayed page still eager-loads its readers, replies and likes.
    def self.thread_page(day: nil, reader_id: nil, page: 1, per_page: 10)
      visible = approved
      roots = visible.where(parent_id: nil)
      roots = roots.where(day: day) if day
      roots = roots.where(reader_id: reader_id) if reader_id

      root_rows = roots.pluck(:id, :created_at)
      reply_activity = visible.where.not(parent_id: nil).group(:parent_id).maximum(:created_at)
      ordered = root_rows.map do |id, created_at|
        [id, [created_at, reply_activity[id]].compact.max]
      end
      ordered.sort_by! { |id, activity_at| [-activity_at.to_f, -id] }

      per_page = per_page.to_i
      per_page = 10 unless per_page.positive?
      pages = [(ordered.length.to_f / per_page).ceil, 1].max
      page = page.to_i.clamp(1, pages)
      page_rows = ordered.slice((page - 1) * per_page, per_page) || []
      ids = page_rows.map(&:first)
      loaded = visible.where(id: ids).with_thread_details.index_by(&:id)

      ThreadPage.new(
        threads: ids.filter_map { |id| loaded[id] },
        activity_by_id: page_rows.to_h,
        page: page,
        pages: pages,
        total: ordered.length
      )
    end

    # Every reflection is visible when written; these are the moderation actions.
    def hide!    = update!(approved: false, moderated_at: Time.current)
    def unhide!  = update!(approved: true, moderated_at: Time.current)
    def hidden?  = !approved
    def reply?   = parent_id.present?

    def liked_by?(reader)
      return false if reader.nil?

      likes.any? { |like| like.reader_id == reader.id }
    end

    # Toggling returns the new state, so a caller can say what happened without
    # asking again.
    def toggle_like!(reader)
      existing = likes.find { |like| like.reader_id == reader.id }
      if existing
        existing.destroy
        likes.reload
        false
      else
        likes.create(reader: reader)
        likes.reload
        true
      end
    end

    def set_like!(reader, liked:)
      if liked
        likes.create_or_find_by!(reader: reader)
      else
        likes.where(reader: reader).destroy_all
      end
      likes.reload
      liked
    end

    # A second's grace: created_at and updated_at differ by microseconds on
    # insert, which would mark every reflection as edited.
    def edited? = updated_at - created_at > 1

    # Visible replies, oldest first: a conversation reads forwards.
    def visible_replies
      if replies.loaded?
        replies.select(&:approved?).sort_by { |reply| [reply.created_at, reply.id] }
      else
        replies.approved.order(created_at: :asc, id: :asc)
      end
    end

    def moderated? = moderated_at.present?

  private

    def capture_origin
      self.track ||= parent.track if parent
      self[:schedule_key] = origin_schedule_key if has_attribute?(:schedule_key)
      return unless has_attribute?(:passage_reference_snapshot)

      self[:passage_reference_snapshot] = (parent ? parent.origin_readings : scheduled_origin_readings).to_json
    end

    def scheduled_origin_readings
      schedule = origin_schedule
      readings = schedule.readings_for(day) || {}
      if origin_schedule_key != LEGACY_SCHEDULE_KEY || day.to_i > Plan::DAYS
        readings.compact.to_h do |key, reference|
          [key, schedule.parts_for(day, key).presence || [reference]]
        end
      else
        readings.compact.transform_values { |reference| [reference] }
      end
    end

    def origin_is_available
      # The reader's calendar limits new threads, not replies to visible threads.
      return if reply?

      if origin_schedule_key != LEGACY_SCHEDULE_KEY &&
         !(has_attribute?(:schedule_key) && has_attribute?(:passage_reference_snapshot))
        errors.add(:base, 'Posting to this plan requires the reflection origin migration')
      end
      return unless day && day > Plan::DAYS && reader

      days = if reader.participation
               reader.plan_days
             else
               PlanRun.find_by(current: true)&.plan_days || Plan::DAYS
             end
      errors.add(:day, 'is outside the plan') unless Plan.valid_day?(day, days: days)
    end

    def normalize_track
      self.track = Plan.normalize_track(track)
    end

    # A reply to a reply would make a tree, and with it the questions of how deep
    # to indent and what hiding a middle node means. One level avoids all of that.
    def valid_reply_parent
      return unless reply?

      if parent.nil? || parent.day != day || parent.hidden?
        errors.add(:parent, 'must be a visible reflection on the same day')
      elsif parent.reply?
        errors.add(:parent, 'is itself a reply')
      end
    end

    def notify_comment_readers
      return unless Bible270.config.mention_notifications && approved?

      replied_to = reply_notification_reader
      deliver_comment_notice(replied_to, :replied) if replied_to
      directly_notified = [reader_id, replied_to&.id].compact
      directly_notified.concat(notify_mentioned_readers(except: directly_notified))
      notify_all_comment_readers(except: directly_notified)
    end

    def notify_newly_mentioned_readers
      return unless saved_change_to_body?

      already = Reader.mentioned_in(body_before_last_save).map(&:id)
      already << parent.reader_id if reply?
      notify_mentioned_readers(except: already)
    end

    def notify_mentioned_readers(except: [])
      return [] unless Bible270.config.mention_notifications

      Reader.mentioned_in(body).each_with_object([]) do |mentioned, notified|
        next if mentioned.id == reader_id
        next if except.include?(mentioned.id)

        deliver_comment_notice(mentioned, :mentioned)
        notified << mentioned.id
      end
    end

    def notify_all_comment_readers(except: [])
      recipient_ids = Reader.all_comment_notification_recipients.where.not(id: except).pluck(:id)
      return if recipient_ids.empty?

      notice = NoticeMailer.comment_posted(comment_id: id, reader_ids: recipient_ids)
      if Bible270.config.registration_notice_deliver_later
        notice.deliver_later
      else
        notice.deliver_now
      end
    rescue StandardError => e
      Rails.logger.error(
        "[bible270] could not send comment_posted notice for comment #{id} " \
        "to #{recipient_ids&.size || 0} readers: #{e.class}: #{e.message}"
      )
    end

    def reply_notification_reader
      return unless reply?

      recipient = parent&.reader
      recipient unless recipient&.id == reader_id
    end

    # Each recipient is isolated so a mail-server failure for one person cannot
    # prevent other people named in the same reflection from being notified.
    def deliver_comment_notice(recipient, action)
      return unless recipient&.wants_comment_notifications?

      notice = NoticeMailer.public_send(action, comment_id: id, reader_id: recipient.id)
      Bible270.config.registration_notice_deliver_later ? notice.deliver_later : notice.deliver_now
    rescue StandardError => e
      Rails.logger.error(
        "[bible270] could not send #{action} notice for comment #{id}: #{e.class}: #{e.message}"
      )
    end
  end
end
