# frozen_string_literal: true

module Bible270
  module PlanHelper
    PASSAGE_LINK_TARGET = 'bible270_scripture'

    BASE_PLAN_OPTIONS = { '270' => ['Bible 270', Plan::DAYS].freeze, '365' => ['Plus95', Plan::EXTENDED_DAYS].freeze }.freeze
    PLAN_DESCRIPTIONS = {
      '270' => 'Read the entire Bible in 9 months.',
      '365' => 'Bible270, then another time through the New Testament, Psalms and Proverbs, in 1 year.',
      Mcheyne::KEY => 'Read the Old Testament once and the New Testament and Psalms twice, in 1 year.',
      Chronological::KEY => 'Read the whole Bible in historical order in 1 year.',
      Thematic::KEY => 'Read the whole Bible in 1 year, rotating through seven themes, one each day.'
    }.freeze

    def b270_track(track, schedule: Plan)
      schedule.track_info(track)
    end

    def b270_fixed_schedule_name(schedule)
      schedule::NAME unless schedule == Plan
    end

    def b270_fixed_plan_description(schedule)
      PLAN_DESCRIPTIONS.fetch(schedule::KEY)
    end

    def b270_plan_options(keys)
      keys.to_h do |key|
        name, days = BASE_PLAN_OPTIONS.fetch(key) do
          schedule = Schedules::FIXED.fetch(key)
          [schedule == Chronological ? 'Chronological' : schedule::NAME, schedule::DAYS]
        end
        [key, [name, days, PLAN_DESCRIPTIONS.fetch(key)]]
      end
    end

    def b270_plan_select_options(plans, full_names: false)
      plans.map do |key, (name, days, _)|
        name = Schedules::FIXED.fetch(key)::NAME if full_names && Schedules::FIXED.key?(key)
        ["#{name} (#{days} days)", key]
      end
    end

    # Path that begins the OmniAuth request phase. Must be POSTed to: OmniAuth
    # 2.0+ refuses GET on its own routes (CVE-2015-9284), so every sign-in
    # control in these views is a button_to, not a link_to.
    def b270_omniauth_path(provider)
      prefix = Bible270.config.omniauth_path_prefix || "#{request.script_name}/auth"
      "#{prefix}/#{provider}"
    end

    def b270_provider_label(provider)
      Bible270.config.label_for_provider(provider)
    end

    # The signed-in reader's translation, falling back to the site default for
    # visitors who aren't signed in.
    # Applies to every page the engine's layout renders, i.e. everything under
    # the mount point. Pages rendered inside a host layout need this in that
    # layout's <head> instead.
    # The footer, from whichever source the host configured. A partial is looked
    # up in the host's view paths as well as the engine's, so 'shared/footer'
    # finds app/views/shared/_footer.html.erb.
    # The footer, from whichever source the host configured. A partial is looked
    # up in the host's view paths as well as the engine's, so 'shared/footer'
    # finds app/views/shared/_footer.html.erb. config.footer_placement decides
    # whether a custom footer replaces the engine's or sits alongside it.
    def b270_footer
      config = Bible270.config
      return if config.footer_style == :none
      return render('bible270/shared/footer') if config.footer_style == :default

      parts = [b270_custom_footer]
      if config.keep_default_footer?
        default = render('bible270/shared/footer')
        config.resolved_footer_placement == :after ? parts.unshift(default) : parts.push(default)
      end

      safe_join(parts)
    end

    def b270_custom_footer
      case Bible270.config.footer_style
      when :partial then render(Bible270.config.footer_partial)
      when :html then content_tag(:footer, Bible270.config.footer_html.html_safe, class: 'b270-footer')
      end
    end

    # Formats every reflection surface through the same sanitizer. Emails opt out
    # of interactive video cards and mention links requiring a mounted request path.
    def b270_comment_body(comment, link_mentions: true, embed_videos: true)
      format = comment.rendered_body_format
      html = if link_mentions
               readers = Bible270::Reader.mentioned_in(comment.body)
               Bible270::CommentFormatter.html(comment.body, format: format, embed_videos: embed_videos) do |handle|
                 reader = readers.find { |candidate| candidate.answers_to?(handle) }
                 reader_path(reader) if reader
               end
             else
               Bible270::CommentFormatter.html(comment.body, format: format, embed_videos: embed_videos)
             end
      html.html_safe
    end

    def b270_comment_text(comment)
      Bible270::CommentFormatter.text(comment.body, format: comment.rendered_body_format)
    end

    def b270_editor_rows(body, columns: 48, minimum: 4)
      rows = body.to_s.split("\n", -1).sum do |line|
        [1, (line.length.to_f / columns).ceil].max
      end
      [minimum, rows].max
    end

    # Backward-compatible plain-text entry point for host views that called the old
    # mention helper directly.
    def b270_with_mentions(body)
      readers = Bible270::Reader.mentioned_in(body)
      html = Bible270::CommentFormatter.html(body, format: Bible270::CommentFormatter::PLAIN) do |handle|
        reader = readers.find { |candidate| candidate.answers_to?(handle) }
        reader_path(reader) if reader
      end
      html.html_safe
    end

    # The mark beside the title in the header. Larger than the favicon and inlined
    # as SVG, so it stays crisp at any size and needs no asset pipeline.
    def b270_mark(size: 38)
      configured = Bible270.config.header_mark
      return nil if configured == false

      if configured.is_a?(String) && configured.present?
        return image_tag(configured, width: size, height: size, alt: '', class: 'b270-mark')
      end

      content_tag :span, Favicon.inline_svg(size: size).html_safe, class: 'b270-mark'
    end

    def b270_favicon_tag
      favicon = Bible270.config.favicon
      return if favicon == false

      href = favicon.presence || Favicon.data_uri
      type = href.start_with?('data:image/svg+xml', 'http') || href.end_with?('.svg') ? 'image/svg+xml' : nil
      tag.link(rel: 'icon', type: type, href: href)
    end

    def b270_bible_version
      current_reader&.effective_bible_version || Translations.resolve(nil)
    end

    def b270_passage_url(reference, version = nil)
      return '#' if reference.blank?

      selected_version = version || b270_bible_version
      source = current_reader&.passage_source.presence || Reader::DEFAULT_PASSAGE_SOURCE
      return Translations.passage_url(reference, selected_version, bible_com: true) if source == 'bible_com'
      if source == 'blue_letter_bible' || Translations.original_languages?(selected_version)
        return Translations.passage_url(reference, selected_version, blue_letter: true)
      end

      Translations.passage_url(reference, selected_version)
    end

    # The named target and noopener are the secure no-JavaScript fallback.
    # Interaction UI retains one opener-backed tab handle on desktop. iOS Safari
    # cannot foreground a reused background tab, so it closes and replaces that
    # script-opened tab on each click. The three fixed providers are trusted for
    # this enhanced path.
    def b270_passage_link(reference, **options)
      data = options.fetch(:data, {}).merge(b270_passage_link: true)
      options.merge!(data: data, target: PASSAGE_LINK_TARGET, rel: 'noopener')
      link_to reference, b270_passage_url(reference), options
    end

    # Fixed-plan tracks can contain both testaments, so use the passage itself
    # rather than its track to label an original-language link.
    def b270_version_tag(version = nil, track: nil, reference: nil)
      label = version || b270_bible_version
      if Translations.original_languages?(label) && (track || reference)
        new_testament = if reference
                          start = Translations.reference_start(reference)
                          start && start.first >= Versification::VERSES.keys.index('Matthew')
                        else
                          %w[nt ga ep].include?(track.to_s)
                        end
        label = label == Translations::ALL_GREEK || new_testament ? 'Greek' : 'Hebrew'
      end

      content_tag :span, "(#{label})", class: 'b270-version'
    end

    def b270_avatar_src(reader)
      return main_app.rails_blob_path(reader.display_avatar, only_path: true) if reader.avatar_uploaded?

      reader.avatar_url.presence
    end

    def b270_avatar(reader, size: 72, loading: 'eager')
      src = b270_avatar_src(reader)
      dimensions = "width:#{size}px;height:#{size}px;line-height:#{size}px"
      unless src
        return content_tag :span, reader.initials, class: 'b270-avatar b270-avatar-fallback',
                                                   style: dimensions, role: 'img', 'aria-label': reader.display_name
      end

      preview_src = reader.avatar_uploaded? ? main_app.rails_blob_path(reader.avatar, only_path: true) : src
      content_tag :span, class: 'b270-avatar-frame', style: dimensions,
                         role: 'img', 'aria-label': reader.display_name do
        image = image_tag src, class: 'b270-avatar', width: size, height: size, alt: reader.display_name,
                               loading: loading, data: { b270_avatar: true, b270_avatar_uploaded: reader.avatar_uploaded?,
                                                         b270_avatar_preview_src: preview_src }
        fallback = content_tag :span, reader.initials, class: 'b270-avatar b270-avatar-fallback', 'aria-hidden': true
        safe_join([image, fallback])
      end
    end

    # Timestamps in the plan's zone rather than UTC. Dates — started_on and the
    # like — need no conversion and are formatted inline.
    def b270_date(time)
      local = Bible270.local_time(time)
      local&.strftime('%b %-d, %Y')
    end

    def b270_datetime(time)
      local = Bible270.local_time(time)
      local&.strftime('%b %-d, %Y at %-I:%M %p')
    end

    def b270_activity_datetime(time)
      local = Bible270.local_time(time)
      local&.strftime('%b %-d, %Y %H:%M')
    end

    def b270_reader_activity_description(activity)
      schedule = activity.schedule || Plan
      title = b270_day_readings(activity.day, schedule: schedule)
      day = "Day #{activity.day}"
      day_label = if schedule == b270_viewer_schedule
                    link_to day, day_path(activity.day), title: title
                  else
                    tag.span(day, title: title)
                  end

      if activity.day_completed?
        safe_join(['completed ', day_label])
      else
        reference = schedule.parts_for(activity.day, activity.track).fetch(activity.part)
        safe_join(["checked off “#{reference}” for ", day_label])
      end
    end

    # Writers may revise their own words; administrators may also correct or
    # moderate any reflection without changing its recorded author.
    def b270_can_edit?(comment)
      return false unless signed_in?

      comment.reader_id == current_reader.id || b270_admin_view?
    end

    def b270_can_delete?(comment)
      return false unless signed_in?

      comment.reader_id == current_reader.id || b270_admin_view?
    end

    # One cell of the day grid. Four views drew this by hand in four slightly
    # different ways; now they all call this.
    #
    # The title attribute carries the readings for pointer users; aria-label also
    # includes date, progress, today, and reflection state for assistive technology.
    def b270_day_cell(day, reader: nil, today: nil, start_date: reader&.effective_start_date,
                      browse_days: reader&.plan_days || Plan::DAYS)
      schedule = b270_grid_schedule(reader)
      readings = b270_day_readings(day, schedule: schedule)
      label = b270_day_cell_label(day, reader: reader, today: today, start_date: start_date, readings: readings)
      options = {
        class: b270_day_cell_classes(day, reader: reader, today: today),
        title: readings,
        aria: { label: label }
      }
      # Public profiles can show another schedule, but a day URL uses the viewer's.
      return tag.span(day, **options) if day > browse_days || schedule != b270_viewer_schedule

      link_to(day, day_path(day), options)
    end

    def b270_day_cell_label(day, reader: nil, today: nil, start_date: reader&.effective_start_date,
                            readings: b270_day_readings(day, schedule: b270_grid_schedule(reader)))
      parts = ["Day #{day}"]
      date = Plan.date_for(day, start_date, days: Plan::EXTENDED_DAYS)
      parts << date.strftime('%A, %B %-d, %Y') if date
      if reader
        status = { complete: 'complete', partial: 'partially read', none: 'not read' }.fetch(reader.day_status(day))
        parts << status
      end
      parts << 'today' if today == day
      parts << 'has reflections' if b270_grid_reflections(reader).include?(day)
      parts << readings
      parts.join('. ')
    end

    # Shared with the admin grid, which is a button_to rather than a link because
    # it toggles the day rather than navigating to it.
    def b270_day_cell_classes(day, reader: nil, today: nil)
      classes = ['b270-cell', b270_day_status_class(reader, day)]
      classes << 'talk' if b270_grid_reflections(reader).include?(day)
      classes << 'now' if today && day == today

      classes.reject(&:blank?).join(' ')
    end

    # "Genesis 1-3 · Matthew 1 · Psalm 1" as plain text, for a title attribute.
    def b270_day_readings(day, schedule: Plan)
      readings = schedule.readings_for(day) || {}
      schedule.tracks_for(day).keys.filter_map { |track| readings[track] }.join(' · ')
    end

    # The same references as links to the passage, in the reader's own translation
    # when they have chosen one — b270_passage_url falls back to the site default
    # for a visitor.
    def b270_day_reading_links(day, schedule: Plan)
      # Keep the base plan's summaries; other tracks may join distinct passages.
      references = if schedule == Plan && day <= Plan::DAYS
                     (schedule.readings_for(day) || {}).values.compact
                   else
                     schedule.present_tracks(day).flat_map { |track| schedule.parts_for(day, track) }
                   end

      safe_join(references.map { |ref| b270_passage_link(ref, class: 'b270-reflink') }, ' · ')
    end

    def b270_reflection_track_options(day, schedule: Plan)
      [['The whole day', '']] + schedule.present_tracks(day).map { |track| [b270_track(track, schedule: schedule)[:label], track] }
    end

    # A profile can render a different schedule from the viewer's layout grid.
    def b270_days_with_reflections(schedule_key = 'bible270')
      return Set.new unless defined?(Bible270::Comment)

      @b270_days_with_reflections ||= {}
      @b270_days_with_reflections[schedule_key] ||= Bible270::Comment.approved.where(parent_id: nil)
        .for_schedule(schedule_key).distinct.pluck(:day).to_set
    rescue StandardError
      Set.new
    end

    def b270_grid_schedule(reader)
      return reader.schedule if reader&.participation
      return b270_current_run_schedule if respond_to?(:b270_current_run_schedule)

      Plan
    end

    def b270_grid_reflections(reader)
      b270_days_with_reflections(Schedules::ALL.key(b270_grid_schedule(reader)))
    end

    def b270_viewer_schedule
      return b270_schedule if respond_to?(:b270_schedule)

      signed_in? ? current_reader.schedule : Plan
    end

    def b270_day_status_class(reader, day)
      return '' unless reader

      case reader.day_status(day)
      when :complete then 'complete'
      when :partial  then 'partial'
      else ''
      end
    end
  end
end
