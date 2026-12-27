# frozen_string_literal: true

module Bible270
  # Small administrative panel: remove readers, adjust their completions, and
  # move them to a given day of the plan.
  #
  # Configured site-admins and UI-appointed admins share panel access.
  # Unauthorized requests 404 so its existence is not advertised.
  class AdminController < ApplicationController
    LAST_BROADCAST_AT = 'last_broadcast_at'
    LAST_BROADCAST_SUBJECT = 'last_broadcast_subject'
    BROADCAST_AUDIENCES = %w[everyone admins].freeze
    READER_SORT_OPTIONS = {
      'first_name' => 'First Name',
      'last_name' => 'Last Name',
      'most_completed' => 'Most days completed',
      'least_completed' => 'Least days completed',
      'most_recent_activity' => 'Most recent activity',
      'least_recent_activity' => 'Least recent activity',
      'consistency' => 'Consistency ranking'
    }.freeze

    before_action :require_admin!
    before_action :require_admin_view!, except: %i[index update_view]
    before_action :load_reader,
                  only: %i[show destroy update_start update_profile update_theme update_notifications update_completion_animation
                           remove_avatar complete_through toggle_day update_participation update_reader_plus95]
    before_action :require_active_reader!, only: %i[update_start complete_through toggle_day]
    rescue_from Participation::ArchivedProgress, with: :archived_progress
    rescue_from PlanRun::StaleRun, with: :stale_run
    rescue_from PlanRun::Plus95Unavailable, with: :plus95_unavailable
    before_action :load_comment, only: %i[hide_comment unhide_comment destroy_comment]

    # ---- enrolment --------------------------------------------------------

    def update_enrollment
      run = PlanRun.current
      run.with_lock do
        raise PlanRun::StaleRun unless run.current?

        case params[:state]
        when 'closed'
          Setting.close_enrollment!
          redirect_to admin_path, notice: 'Closed to new readers. Existing readers can still sign in.'
        when 'open'
          Setting.open_enrollment!
          redirect_to admin_path, notice: 'Open to new readers.'
        else
          redirect_to admin_path, alert: 'Choose whether enrollment is open or closed. Nothing was changed.'
        end
      end
    end

    def restart
      unless params[:confirm_restart] == '1'
        return redirect_to admin_path, alert: 'Confirm starting a new run: admins start fresh and other readers become alumni. Nothing was changed.'
      end

      choice = params.fetch(:plan_choice) do
        plus95 = params.fetch(:plus95_enabled, '0')
        unless %w[0 1].include?(plus95)
          return redirect_to admin_path, alert: 'Choose whether to include +95. Nothing was changed.'
        end

        plus95 == '1' ? '365' : '270'
      end
      schedule_key = case choice
                     when '270', '365' then Schedules::DEFAULT_KEY
                     when *Schedules::FIXED.keys then choice
                     else raise PlanRun::InvalidSchedule
                     end

      PlanRun.restart!(start_date: params[:start_date], expected_run_id: params[:expected_run_id],
                       plus95_enabled: choice == '365', schedule_key: schedule_key)
      redirect_to admin_path,
                  notice: 'Started a new run and opened enrollment. Admins and Site-admins are active with zero progress and no personal start date; other readers are alumni. Past progress, reflections and admin roles are preserved.'
    rescue PlanRun::InvalidStartDate
      redirect_to admin_path, alert: 'Choose a valid start date. Nothing was changed.'
    rescue PlanRun::StaleRun
      redirect_to admin_path, alert: 'The current run changed. Reload this page before starting a new run. Nothing was changed.'
    rescue PlanRun::InvalidSchedule
      redirect_to admin_path, alert: 'Choose a supported reading plan. Nothing was changed.'
    rescue PlanRun::ScheduleUnavailable
      redirect_to admin_path, alert: 'Install the pending database migrations before starting a run with this reading plan. Nothing was changed.'
    end

    def update_plus95
      plus95 = params[:plus95_enabled]
      unless %w[0 1].include?(plus95)
        return redirect_to admin_path, alert: 'Choose whether to enable or disable +95. Nothing was changed.'
      end

      PlanRun.update_plus95!(enabled: plus95 == '1', expected_run_id: params[:expected_run_id])
      notice = if plus95 == '1'
                 'Run default: 365 days (+95). Reader overrides are unchanged.'
               else
                 'Run default: 270 days. Reader overrides and extra check-offs are preserved; reflections stay visible.'
               end
      redirect_to admin_path, notice: notice
    rescue PlanRun::InvalidSchedule
      redirect_to admin_path, alert: '+95 cannot be changed on a fixed reading plan. Nothing was changed.'
    end

    def update_reader_plus95
      membership = @reader.update_plan_length!(
        params[:plus95_override], expected_participation_id: params[:participation_id], confirmed: params[:confirm_restart] == '1'
      )
      notice = if membership.id.to_s == params[:participation_id].to_s
                 "Reader’s plan length is now #{membership.plan_days} days."
               else
                 'The reader’s new plan starts today on Day 1.'
               end
      redirect_to admin_reader_path(@reader), notice: notice
    rescue Participation::PlanChangeConfirmationRequired
      flash[:b270_plan_change] = { 'choice' => params[:plus95_override], 'participation_id' => params[:participation_id] }
      redirect_to admin_reader_path(@reader, anchor: 'b270-reader-plus95'), status: :see_other
    rescue Participation::InvalidPlanLength
      redirect_to admin_reader_path(@reader), alert: 'Choose a plan length. Nothing was changed.'
    rescue PlanRun::Plus95Unavailable, Participation::PersonalRestartUnavailable
      redirect_to admin_reader_path(@reader),
                  alert: 'Install the pending database migrations before changing this setting. Nothing was changed.'
    end

    def revert
      unless params[:confirm_revert] == '1'
        return redirect_to admin_path, alert: 'Confirm that you want to restore the previous run. Nothing was changed.'
      end

      PlanRun.revert!(expected_run_id: params[:expected_run_id])
      redirect_to admin_path,
                  notice: 'Previous run restored with saved reader statuses, calendars and enrollment settings for everyone, including admins. Both runs’ progress, reflections and roles are preserved.'
    rescue PlanRun::CannotRevert
      redirect_to admin_path, alert: 'There is no saved restart to revert. Nothing was changed.'
    rescue PlanRun::StaleRun
      redirect_to admin_path, alert: 'The current run changed. Reload this page before reverting. Nothing was changed.'
    end

    def update_participation
      unless %w[active alumni].include?(params[:status])
        return redirect_to participation_return_path, alert: 'Choose Active or Alumni. Nothing was changed.'
      end

      run = PlanRun.current
      run.with_lock do
        unless run.current? && run.id.to_s == params[:expected_run_id].to_s
          raise PlanRun::StaleRun
        end

        @reader.reload
        params[:status] == 'active' ? @reader.activate! : @reader.archive!
      end
      notice = params[:status] == 'active' ? 'Reader is active in the current run.' : 'Reader marked as alumni. Progress and history are preserved.'
      redirect_to participation_return_path, notice: notice
    rescue PlanRun::StaleRun
      redirect_to participation_return_path, alert: 'The current run changed. Reload this page before changing membership. Nothing was changed.'
    end

    def update_run_start
      if with_current_run { Setting.set_run_start_date!(params[:start_date]) }
        date = Setting.run_start_date
        redirect_to admin_path, notice: "Current run start date changed to #{date.strftime('%B %-d, %Y')}."
      else
        redirect_to admin_path, alert: 'Choose a valid start date.'
      end
    end

    def reset_run_start
      date = with_current_run do
        Setting.clear_run_start_date!
        Setting.run_start_date
      end
      notice = if date
                 "Current run now uses the configured start date, #{date.strftime('%B %-d, %Y')}."
               else
                 'Current run now uses the configured undated schedule.'
               end
      redirect_to admin_path, notice: notice
    end

    def update_view
      case params[:view]
      when 'reader'
        session[:bible270_reader_view_id] = current_reader.id
        redirect_to root_path, status: :see_other,
                               notice: 'Non-admin view is on. Use Admin to return to admin view.'
      when 'admin'
        session.delete(:bible270_reader_view_id)
        redirect_to admin_path, status: :see_other, notice: 'Admin view restored.'
      else
        redirect_to admin_path, status: :see_other, alert: 'Choose admin or non-admin view. Nothing was changed.'
      end
    end

    def index
      return render :reader_view if b270_reader_view?

      @active_readers_session_key = session[:b270_active_readers_session_key] ||= SecureRandom.hex(16)
      @enrollment_closed = Setting.enrollment_closed?
      @enrollment_closed_at = Setting.enrollment_closed_at
      @days_completed = Reader.completed_days_by_id
      @reader_sort_options = READER_SORT_OPTIONS
      @reader_sort = READER_SORT_OPTIONS.key?(params[:sort]) ? params[:sort] : 'first_name'
      @current_run = PlanRun.current

      @alumni_count = Reader.alumni.count
      readers = Reader.active.with_avatar.load
      @recent_reader_activities = Checkoff.recent_activity_by_reader(readers.map(&:id))
      @reader_report = ReaderProgressReport.new(
        readers: readers,
        completed_days: @days_completed,
        recent_activities: @recent_reader_activities,
        sort: @reader_sort
      )
      @readers = @reader_report.sorted_readers
      @alumni = Reader.alumni.with_avatar.to_a
      @alumni_activities = {}
      @alumni_completed_runs = {}
      if @alumni.any?
        alumni_ids = @alumni.map(&:id)
        @alumni_activities = Checkoff.recent_activity_by_reader(alumni_ids)
        @alumni_completed_runs = Participation.completed_runs_by_reader(alumni_ids)
        @alumni_report = ReaderProgressReport.new(
          readers: @alumni, completed_days: @days_completed,
          recent_activities: @alumni_activities, sort: @reader_sort
        )
        @alumni = @alumni_report.sorted_readers
      end
      @run_start_date = Setting.run_start_date
      @configured_start_date = Bible270.config.start_date
      @run_start_date_overridden = Setting.run_start_date_overridden?
      @personal_calendar_readers = @readers.count(&:own_start_date?)
      @shared_calendar_readers = @readers.size - @personal_calendar_readers
      reachable_readers = @readers.select { |reader| reader.email.present? }
      @reachable = reachable_readers.size
      @reachable_admins = broadcast_recipients('admins').count
      @last_broadcast_at = parsed_time(Setting.read(LAST_BROADCAST_AT))
      @last_broadcast_subject = Setting.read(LAST_BROADCAST_SUBJECT)
      @scripture_frame_defaults = ScriptureFrames.defaults
      @scripture_frame_default_settings_available = ScriptureFrames.default_settings_available?
      @disabled_default_scripture_frame_ids = ScriptureFrames.disabled_default_ids
      @scripture_frame_storage = ScriptureFrames.custom_available?
      @custom_scripture_frames = @scripture_frame_storage ? ScriptureFrames.in_biblical_order(ScriptureFrame.order(:id).to_a) : []
    end

    def show
      @current_run = PlanRun.current
      @past_participations = @reader.participations.where(active: false).includes(:plan_run).order(plan_run_id: :desc, id: :desc).load
      @history_completed_days = Checkoff.completed_days_by_participation(@past_participations.map(&:id))
      @comment_notifications_available = comment_notifications_available_for?(@reader)
      @completion_dove_preference_available = completion_dove_available_for(@reader)
      @days_completed = @reader.days_completed
      @comments = @reader.comments.includes(likes: :reader).order(created_at: :desc).limit(50)
    end

    # ---- reflections ------------------------------------------------------

    # Everything is visible by default; this lists it all so anything unsuitable
    # can be taken down.
    def comments
      scope = Comment.with_reader_avatars.includes(parent: :reader).order(created_at: :desc)
      @filter = params[:filter].to_s
      scope = scope.hidden if @filter == 'hidden'
      scope = scope.approved if @filter == 'visible'
      @comments = scope.limit(200)
      @hidden_count = Comment.hidden.count
    end

    def hide_comment
      @comment.hide!
      redirect_back_to_comments "Hidden #{@comment.reader.display_name}'s reflection on day #{@comment.day}."
    end

    def unhide_comment
      @comment.unhide!
      redirect_back_to_comments "Restored #{@comment.reader.display_name}'s reflection on day #{@comment.day}."
    end

    def destroy_comment
      day = @comment.day
      @comment.destroy
      redirect_back_to_comments "Deleted the reflection on day #{day}."
    end

    def destroy
      name = @reader.display_name
      denial = nil
      # Role changes use the same row lock, so deletion cannot authorize against
      # a stale role while a site-admin promotes this reader.
      @reader.with_lock do
        if Bible270.config.site_admin?(@reader)
          denial = 'Configured site-admins cannot be removed here. Their privileges are controlled by configuration.'
        elsif Bible270.config.admin?(@reader) && !b270_site_admin?
          denial = 'Only a site-admin may remove an admin.'
        else
          @reader.destroy!
        end
      end
      if denial
        redirect_to admin_reader_path(@reader), alert: denial
      else
        redirect_to admin_path, notice: "Removed #{name} and all their check-offs and reflections."
      end
    end

    # Put the reader on a given day as of today, or set an explicit start date.
    def broadcast
      subject = params[:subject].to_s.strip
      body = params[:body].to_s.strip
      audience = params[:audience].presence || 'everyone'

      unless BROADCAST_AUDIENCES.include?(audience)
        return redirect_to admin_path, alert: 'Choose who should receive the message. Nothing was sent.'
      end
      if subject.empty? || body.empty?
        return redirect_to(admin_path, alert: 'A message needs both a subject and something to say.')
      end

      recipients = broadcast_recipients(audience)
      noun = audience == 'admins' ? 'admin' : 'reader'
      if recipients.empty?
        alert = audience == 'admins' ? 'No admins have an email address.' : 'Nobody has an email address.'
        return redirect_to admin_path, alert: alert
      end

      recipient_count = recipients.count
      sent = deliver_broadcast(recipients, subject, body)
      later = Bible270.config.registration_notice_deliver_later

      if sent.zero?
        action = later ? 'queued' : 'sent'
        return redirect_to admin_path, alert: "The message could not be #{action} to any #{noun.pluralize}."
      end

      Setting.write(LAST_BROADCAST_AT, Time.current.iso8601)
      Setting.write(LAST_BROADCAST_SUBJECT, subject)

      action = later ? 'Queued for' : 'Sent to'
      failures = recipient_count - sent
      notice = "#{action} #{sent} #{noun.pluralize(sent)}."
      notice += " #{failures} #{noun.pluralize(failures)} could not be #{later ? 'queued' : 'sent'}." if failures.positive?
      redirect_to admin_path, notice: notice
    end

    def update_bible_version
      reader = Reader.find_by(id: params[:id])
      return redirect_to(admin_path, alert: 'No such reader.') if reader.nil?

      code = params[:bible_version].to_s
      source = params[:passage_source].presence || Reader::DEFAULT_PASSAGE_SOURCE
      unless Reader::PASSAGE_SOURCES.include?(source)
        return redirect_to admin_reader_path(reader), alert: 'That is not a reading-link source on the list.'
      end

      # Blank means "no preference": the reader follows the site default, which is
      # not the same as choosing whichever translation the site happens to use now.
      if code.empty?
        reader.update(bible_version: nil, passage_source: source)
        return redirect_to admin_reader_path(reader),
                           notice: "#{reader.display_name} now follows the site default " \
                                   "(#{Bible270.config.bible_version})."
      end

      if reader.update_bible_version(code)
        reader.update_column(:passage_source, source)
        redirect_to admin_reader_path(reader),
                    notice: "#{reader.display_name} now reads the #{reader.bible_version_label}."
      else
        redirect_to admin_reader_path(reader), alert: 'That is not a translation on the list.'
      end
    end

    def update_start
      if params[:start_date].present?
        # The administrator may store an individual date even when personal
        # calendars are currently disabled for this installation.
        if @reader.set_start_date!(params[:start_date])
          redirect_to admin_reader_path(@reader),
                      notice: "Start date set to #{@reader.started_on.strftime('%B %-d, %Y')}."
        else
          redirect_to admin_reader_path(@reader),
                      alert: "Couldn't read #{params[:start_date].inspect} as a date."
        end
      elsif params[:day].present?
        day = strict_integer(params[:day], 1..@reader.plan_days)
        if day && @reader.restart_on!(day: day)
          redirect_to admin_reader_path(@reader),
                      notice: "#{@reader.display_name} is now on day #{day}."
        else
          redirect_to admin_reader_path(@reader), alert: "Give a start date or a day between 1 and #{@reader.plan_days}."
        end
      else
        redirect_to admin_reader_path(@reader), alert: "Give a start date or a day between 1 and #{@reader.plan_days}."
      end
    end

    # Name and picture together, mirroring what a reader can change about
    # themselves on their own profile.
    def update_profile
      attributes = {}
      if params[:first_name].present? || params[:last_name].present?
        attributes = Names.normalize(params[:first_name], params[:last_name])
        unless attributes
          return redirect_to admin_reader_path(@reader), alert: 'Needs both a first and last name.'
        end
      end

      AvatarImages.update!(@reader, attributes, upload: params[:avatar].presence)
      redirect_to admin_reader_path(@reader), notice: 'Updated.'
    rescue AvatarOptimizer::Error, AvatarImages::Error => e
      redirect_to admin_reader_path(@reader), alert: e.message
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved
      redirect_to admin_reader_path(@reader), alert: 'The profile could not be saved. Please try again.'
    end

    def update_theme
      unless Reader.display_mode_column?
        return render_theme_error('Run the pending Bible270 database migration before changing the theme.')
      end

      mode = params[:display_mode].to_s
      return render_theme_error('Choose a theme from the list.') unless Reader::DISPLAY_MODES.include?(mode)

      @reader.reload unless @reader.has_attribute?(:display_mode)
      @reader.update!(display_mode: mode)
      respond_to do |format|
        format.json { render json: { display_mode: @reader.display_mode } }
        format.html { redirect_to admin_reader_path(@reader), notice: 'Theme updated.' }
      end
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
      message = e.record ? e.record.errors.full_messages.to_sentence : nil
      render_theme_error("The theme could not be saved. #{message.presence || 'Please try again.'}")
    end

    def update_notifications
      unless Bible270.config.mention_notifications
        return redirect_to admin_reader_path(@reader), alert: 'Reflection emails are disabled for this installation.'
      end
      unless comment_notifications_available_for?(@reader)
        return redirect_to admin_reader_path(@reader),
                           alert: 'Run the pending Bible270 database migration before changing reflection emails.'
      end

      level = params[:comment_notifications].to_s
      unless Reader::COMMENT_NOTIFICATION_LEVELS.include?(level)
        return redirect_to admin_reader_path(@reader), alert: 'Choose a reflection email setting from the list.'
      end

      @reader.update_comment_notification_level!(level)
      redirect_to admin_reader_path(@reader), notice: 'Reflection email setting updated.'
    end

    def update_completion_animation
      unless completion_dove_available_for(@reader)
        alert = 'Run the pending Bible270 database migration before changing the completion animation.'
        return redirect_to(admin_reader_path(@reader), alert: alert)
      end

      @reader.update!(completion_dove_disabled: params[:completion_dove_disabled] == '1')
      redirect_to admin_reader_path(@reader), notice: 'Completion animation setting updated.'
    end

    def remove_avatar
      @reader.remove_avatar!
      redirect_to admin_reader_path(@reader), notice: "Removed #{@reader.display_name}'s picture."
    end

    def complete_through
      day = strict_integer(params[:day], 0..@reader.plan_days)
      unless day && @reader.mark_through!(day)
        return redirect_to admin_reader_path(@reader), alert: "Give a day between 0 and #{@reader.plan_days}."
      end

      redirect_to admin_reader_path(@reader),
                  notice: day.zero? ? 'All check-offs cleared.' : "Marked days 1-#{day} complete."
    end

    def toggle_day
      day = strict_integer(params[:day], 1..@reader.plan_days)
      unless day && @reader.toggle_day!(day)
        return redirect_to admin_reader_path(@reader), alert: 'That day is outside the plan.'
      end

      redirect_to admin_reader_path(@reader, anchor: "day-#{day}")
    end

    # Failures are counted rather than raised: one bad address must not stop the
    # rest of the message going out, and the admin is told how many were sent.
    # A stored timestamp that cannot be read is treated as absent rather than
    # blowing up the admin page.
    def parsed_time(value)
      return nil if value.blank?

      Time.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end

    def broadcast_recipients(audience)
      recipients = Reader.where.not(email: [nil, '']).order(:id)
      return recipients.active if audience == 'everyone'

      admin_ids = recipients.select { |reader| Bible270.config.admin?(reader) }.map(&:id)
      recipients.where(id: admin_ids)
    end

    def deliver_broadcast(recipients, subject, body)
      later = Bible270.config.registration_notice_deliver_later
      sent = 0

      recipients.find_each do |reader|
        mail = NoticeMailer.broadcast(reader_id: reader.id, subject: subject, body: body)
        later ? mail.deliver_later : mail.deliver_now
        sent += 1
      rescue StandardError => e
        Rails.logger.error("[bible270] broadcast to reader #{reader.id} failed: #{e.class}: #{e.message}")
      end

      sent
    end

  private

    def participation_return_path
      return admin_reader_path(@reader) unless params[:return_to] == 'admin'

      sort = READER_SORT_OPTIONS.key?(params[:sort]) ? params[:sort] : 'first_name'
      admin_path(sort: sort)
    end

    def require_active_reader!
      return archived_progress if @reader.alumni?

      return unless params.key?(:participation_id) && params[:participation_id].to_s != @reader.participation.id.to_s

      stale_run
    end

    def with_current_run
      run = PlanRun.current
      run.with_lock do
        unless run.current? && (!params.key?(:expected_run_id) || params[:expected_run_id].to_s == run.id.to_s)
          raise PlanRun::StaleRun
        end

        yield
      end
    end

    def plus95_unavailable
      redirect_to admin_path, alert: 'Install the +95 database migration before changing this setting. Nothing was changed.'
    end

    def stale_run
      redirect_to admin_path, alert: 'The current run changed. Reload this page before making changes. Nothing was changed.'
    end

    def archived_progress
      redirect_to admin_reader_path(@reader), alert: 'Alumni progress is read-only. Reactivate this reader in the current run before changing progress.'
    end

    def render_theme_error(message)
      respond_to do |format|
        format.json { render json: { error: message }, status: :unprocessable_entity }
        format.html { redirect_to admin_reader_path(@reader), alert: message }
      end
    end

    def comment_notifications_available_for?(reader)
      return false unless Bible270.config.mention_notifications && Reader.comment_notification_columns?

      reader.reload unless reader.has_attribute?(:notify_on_all_comments)
      true
    end

    def completion_dove_available_for(reader)
      available = Reader.completion_dove_column?
      reader.reload if available && !reader.has_attribute?('completion_dove_disabled')
      available
    end

    def load_comment
      @comment = Comment.find_by(id: params[:id])
      return if @comment

      redirect_to admin_comments_path, alert: 'Reflection not found.'
    end

    def redirect_back_to_comments(notice)
      redirect_to(url_from(params[:return_to]) || admin_comments_path, notice: notice)
    end

    def load_reader
      @reader = Reader.find_by(id: params[:id])
      return if @reader
      if action_name == 'update_theme' && request.format.json?
        return render_theme_error('Reader not found.')
      end

      redirect_to admin_path, alert: 'Reader not found.'
    end

    def strict_integer(value, range)
      integer = Integer(value.to_s, 10, exception: false)
      integer if range.cover?(integer)
    end
  end
end
