# frozen_string_literal: true

module Bible270
  class DaysController < ApplicationController
    def index
      load_schedule
      @plan_totals = Plan.totals

      @start_day = current_reader&.current_day || 1
      # nil outside the plan's window, so no "Go to today" before it begins
      @today_day = current_reader&.today_day
      @community_start_date = Setting.run_start_date
    end

    def show
      load_schedule
      @day = params[:day].to_i
      return outside_plan unless Plan.valid_day?(@day, days: Plan::EXTENDED_DAYS)

      @reflection_schedule_key = params.fetch(:reflection_plan) { legacy_reflection_target&.origin_schedule_key || @schedule_key }
      return outside_plan unless Comment::SCHEDULE_KEYS.include?(@reflection_schedule_key)

      @reflection_plan_label = Comment.plan_label(@reflection_schedule_key, @day)
      @comments = Comment.threads_for_day(@day).for_schedule(@reflection_schedule_key)
      @discussion_only = @reflection_schedule_key != @schedule_key || !Plan.valid_day?(@day, days: b270_plan_days)
      return outside_plan if @discussion_only && @comments.empty?

      @editing_comment_id = editing_comment_id
      parent = reply_parent
      if current_reader && (!@discussion_only || parent)
        @new_comment = Comment.new_for_composer(day: @day, reader: current_reader, parent: parent)
      end
      return if @discussion_only

      @readings = @schedule.readings_for(@day)
      @reader_tracks = current_reader ? current_reader.read_tracks_for(@day) : []
      @day_just_completed = flash[:b270_day_just_completed].to_i == @day
      @completion_event_id = flash[:b270_completion_event_id] if @day_just_completed

      @completers = Reader.completers_for(@day, schedule: @schedule)
    end

  private

    def load_schedule
      @schedule = b270_schedule
      @schedule_key = b270_schedule_key
    end

    def outside_plan
      redirect_to root_path, alert: 'That day is outside the plan.'
    end

    # Old action links did not carry a plan. After a restart, a visible target
    # still identifies its original discussion without changing bare day URLs.
    def legacy_reflection_target
      return unless current_reader
      return Comment.for_day(@day).find_by(id: params[:reply_to]) if params[:reply_to].present?
      return if params[:edit].blank?

      editable_reflections.find_by(day: @day, id: params[:edit])
    end

    # The reflection the reader has asked to edit: their own, or any reflection
    # when they are an administrator. Anything else is ignored rather than refused.
    def editing_comment_id
      return nil if params[:edit].blank? || current_reader.nil?

      editable_reflections.for_schedule(@reflection_schedule_key).where(day: @day, id: params[:edit]).pick(:id)
    end

    def editable_reflections
      comments = b270_admin_view? ? Comment.all : current_reader.comments
      comments.publicly_visible
    end

    # The reflection being replied to, if the link carried one and it is a
    # top-level reflection: a reply to a reply is not allowed.
    def reply_parent
      return if params[:reply_to].blank? || current_reader.nil?

      @comments.find { |comment| comment.id.to_s == params[:reply_to] }
    end
  end
end
