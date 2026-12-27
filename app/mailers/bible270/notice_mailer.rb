# frozen_string_literal: true

module Bible270
  # Transactional mail for readers and notices for whoever runs the plan.
  class NoticeMailer < ApplicationMailer
    def new_reader(reader_id:, recipients:)
      @reader = Reader.find_by(id: reader_id)
      # Blanks dropped rather than trusting the caller: ['']  is not blank — a
      # one-element array never is — so it would otherwise have been sent to an
      # empty address, which fails at the SMTP server rather than here.
      addresses = Array(recipients).map { |address| address.to_s.strip }.reject(&:empty?)
      return message.perform_deliveries = false if @reader.nil? || addresses.empty?

      @app_name = Bible270.config.app_name
      @total = Reader.active.count
      @admin_url = admin_url_for(@reader)

      mail to: addresses, subject: "#{@app_name}: #{@reader.display_name} has joined"
    end

    def mentioned(comment_id:, reader_id:)
      return message.perform_deliveries = false unless prepare_comment_notice(comment_id, reader_id)

      @heading = "#{@author.display_name} mentioned you"
      @introduction = "#{@author.display_name} mentioned you in a reflection on day #{@comment.day}."
      @reason = 'You are getting this because you asked to be emailed about replies and mentions.'
      deliver_comment_notice("#{@app_name}: #{@author.display_name} mentioned you on day #{@comment.day}")
    end

    def replied(comment_id:, reader_id:)
      return message.perform_deliveries = false unless prepare_comment_notice(comment_id, reader_id)

      @heading = "#{@author.display_name} replied to your reflection"
      @introduction = "#{@author.display_name} replied to your reflection on day #{@comment.day}."
      @reason = 'You are getting this because you asked to be emailed about replies and mentions.'
      deliver_comment_notice("#{@app_name}: #{@author.display_name} replied on day #{@comment.day}")
    end

    def comment_posted(comment_id:, reader_ids:)
      return message.perform_deliveries = false unless prepare_comment(comment_id)

      addresses = all_comment_addresses(reader_ids)
      return message.perform_deliveries = false if addresses.empty?

      kind = @comment.reply? ? 'reply' : 'reflection'
      @heading = "#{@author.display_name} posted a #{kind}"
      @introduction = "#{@author.display_name} posted a #{kind} on day #{@comment.day}."
      @reason = 'You are getting this because you asked to be emailed about every new reflection and reply.'
      mail bcc: addresses,
           subject: "#{@app_name}: #{@author.display_name} posted a #{kind} on day #{@comment.day}",
           template_name: 'comment_notice'
    end

    def daily_reminder(reader_id:, day:, on: Bible270.today)
      @reader = Reader.find_by(id: reader_id)
      return message.perform_deliveries = false unless Bible270.config.daily_reminders?
      return message.perform_deliveries = false if @reader.nil? || @reader.alumni? || !@reader.daily_reminders? || @reader.email.blank?

      @day = day.to_i
      @on = Plan.to_date(on)
      return message.perform_deliveries = false unless @on && Plan.valid_day?(@day, days: @reader.plan_days)

      schedule = @reader.schedule
      readings = schedule.readings_for(@day)
      @readings = schedule.tracks_for(@day).filter_map do |track, info|
        reference = readings[track]
        [info.fetch(:label), reference] if reference
      end
      @app_name = Bible270.config.app_name
      @schedule_name = Mcheyne::NAME if @reader.mcheyne?
      # This opens the signed-in reader’s own reading day, not a reflection-only discussion.
      @day_url = day_url_for(@day)
      @profile_url = profile_url

      mail to: @reader.email, subject: "#{@app_name}: day #{@day} reading reminder"
    end

    # A message from whoever runs the plan to one reader. Sent individually rather
    # than as one email with everyone in bcc: a bcc list of a hundred addresses is
    # a spam signal, and it means nobody can be greeted by name or unsubscribe
    # meaningfully.
    def broadcast(reader_id:, subject:, body:)
      @reader = Reader.find_by(id: reader_id)
      return message.perform_deliveries = false if @reader.nil? || @reader.email.blank?
      return message.perform_deliveries = false if subject.to_s.strip.empty? || body.to_s.strip.empty?

      @body = body.to_s
      @app_name = Bible270.config.app_name
      @plan_url = plan_url

      mail to: @reader.email, subject: subject.to_s.strip
    end

  private

    # A mailer has no request, so the host is config.mailer_host or nothing. No
    # link is better than a broken one.
    #
    # The mount prefix needs no help: a mounted engine's url_helpers already
    # resolve it from the real mount point in routes.rb. Passing script_name from
    # config.mount_at was worse than useless — ignored when blank, and overriding
    # the true prefix when not, so a config that disagreed with routes.rb would
    # have produced links to nowhere.
    def plan_url
      engine_url(:root_url)
    end

    def day_url_for(day)
      engine_url(:day_url, day)
    end

    def admin_url_for(reader)
      engine_url(:admin_reader_url, reader)
    end

    def profile_url
      engine_url(:profile_url)
    end

    def prepare_comment_notice(comment_id, reader_id)
      return false unless prepare_comment(comment_id)

      @reader = Reader.find_by(id: reader_id)
      return false if @reader.nil? || @reader.email.blank?
      return false unless @reader.wants_comment_notifications?

      true
    end

    def prepare_comment(comment_id)
      return false unless Bible270.config.mention_notifications

      @comment = Comment.publicly_visible.find_by(id: comment_id)
      return false if @comment.nil?

      @author = @comment.reader
      @app_name = Bible270.config.app_name
      @day_url = engine_url(:day_url, @comment.day, **@comment.discussion_route_options,
                            anchor: "comment-#{@comment.id}")
      @profile_url = profile_url
      true
    end

    def all_comment_addresses(reader_ids)
      Reader.all_comment_notification_recipients
        .where(id: Array(reader_ids))
        .where.not(id: @comment.reader_id)
        .pluck(:email)
        .map(&:strip)
        .uniq(&:downcase)
    end

    def deliver_comment_notice(subject)
      mail to: @reader.email, subject: subject, template_name: 'comment_notice'
    end

    def engine_url(helper, *, **)
      host = Bible270.config.mailer_host
      return nil if host.blank?

      Bible270::Engine.routes.url_helpers.public_send(
        helper, *, **,
        host: host,
        protocol: host.start_with?('localhost') ? 'http' : 'https'
      )
    rescue StandardError
      nil
    end
  end
end
