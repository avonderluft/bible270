# frozen_string_literal: true

module Bible270
  class CommentsController < ApplicationController
    def index
      visited_at = Time.current
      load_reflection_filters
      load_reflection_page
      load_new_reflections
      current_reader&.mark_reflections_seen!(visited_at)
    end

    def preview
      return unless require_reader!

      attributes = { body: params.dig(:comment, :body).to_s }
      attributes[:body_format] = CommentFormatter::MARKDOWN if Comment.body_format_column?
      render partial: 'bible270/comments/body', locals: { comment: Comment.new(attributes) }
    end

    def create
      return unless require_reader!

      @day = params[:day].to_i
      requested_plan = params[:reflection_plan]
      head :bad_request and return unless valid_reflection_target?(requested_plan)

      attributes = comment_params
      parent_id = attributes.delete(:parent_id).presence
      parent = visible_reply_parent(parent_id, requested_plan) if parent_id
      reflection_plan = requested_plan || parent&.origin_schedule_key || b270_schedule_key
      @discussion_only = reflection_plan != b270_schedule_key || !Plan.valid_day?(@day, days: b270_plan_days)
      head :bad_request and return if @discussion_only && !parent
      return head(:conflict) if parent_id.nil? && stale_composer?(requested_plan)

      @comment = current_reader.comments.new(attributes.merge(day: @day, parent: parent))
      return render_create_error unless save_new_comment(parent_id)

      render_create_success
    end

    def update
      return unless require_reader!

      @comment = editable_comment
      head :not_found and return unless @comment

      @day = @comment.day
      attributes = comment_params.except(:parent_id)
      attributes.delete(:track) if @comment.reply?
      if @comment.update(attributes)
        respond_to do |format|
          format.turbo_stream
          format.html do
            redirect_to comment_day_path(anchor: "comment-#{@comment.id}"),
                        flash: { b270_interaction_status: 'Changes saved.' }
          end
        end
      else
        respond_to do |format|
          format.turbo_stream do
            render turbo_stream: turbo_stream.replace("comment-#{@comment.id}",
                                                      partial: 'bible270/comments/edit_form',
                                                      locals: { comment: @comment }),
                   status: :unprocessable_entity
          end
          format.html do
            redirect_to comment_day_path(edit: @comment.id, anchor: "comment-#{@comment.id}"),
                        alert: @comment.errors.full_messages.to_sentence
          end
        end
      end
    end

    def destroy
      return unless require_reader!

      @comment = deletable_comment
      head :not_found and return unless @comment

      @day = @comment.day
      @comment.destroy
      respond_to do |format|
        format.turbo_stream
        format.html { redirect_to comment_day_path }
      end
    end

  private

    def valid_reflection_target?(requested_plan)
      Plan.valid_day?(@day, days: Plan::EXTENDED_DAYS) &&
        (!params.key?(:reflection_plan) || Comment::SCHEDULE_KEYS.include?(requested_plan))
    end

    def stale_composer?(requested_plan)
      if params.key?(:participation_id)
        params[:participation_id].to_s != current_reader.participation&.id.to_s
      else
        requested_plan.nil? && b270_schedule == Mcheyne
      end
    end

    def save_new_comment(parent_id)
      return @comment.save if parent_id.nil? || @comment.parent

      @comment.errors.add(:parent, 'must be a visible reflection on the same plan and day')
      false
    end

    def visible_reply_parent(id, requested_plan)
      parents = Comment.for_day(@day)
      parents = parents.for_schedule(requested_plan) if requested_plan
      parents.find_by(id: id)
    end

    def comment_day_path(**)
      day_path(@day, **@comment.discussion_route_options(viewer_schedule_key: b270_schedule_key), **)
    end

    def render_create_success
      respond_to do |format|
        format.turbo_stream { render :create }
        format.html do
          message = @comment.reply? ? 'Reply posted.' : 'Reflection posted.'
          redirect_to comment_day_path(anchor: "comment-#{@comment.id}"),
                      flash: { b270_interaction_status: message }
        end
      end
    end

    def render_create_error
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.replace('new_comment_form', partial: 'bible270/comments/form',
                                                                        locals: { day: @day, comment: @comment }),
                 status: :unprocessable_entity
        end
        format.html do
          redirect_to comment_day_path(reply_to: @comment.parent_id, anchor: 'new_comment_form'),
                      alert: @comment.errors.full_messages.to_sentence
        end
      end
    end

    def load_reflection_filters
      root_reflections = Comment.approved.where(parent_id: nil)
      @days_with_reflections = root_reflections.distinct.pluck(:day).sort
      reader_ids = root_reflections.distinct.pluck(:reader_id)
      @reflection_readers = Reader.where(id: reader_ids).to_a.sort_by(&:sort_name)

      requested_day = params[:day].presence&.to_i
      @reflection_day = requested_day if @days_with_reflections.include?(requested_day)

      requested_reader = params[:reader_id].presence&.to_i
      @reflection_reader_id = requested_reader if reader_ids.include?(requested_reader)
    end

    def load_reflection_page
      result = Comment.thread_page(
        day: @reflection_day,
        reader_id: @reflection_reader_id,
        page: params[:page],
        per_page: Bible270.config.reflections_page_size
      )
      @threads = result.threads
      @thread_activity = result.activity_by_id
      @reflection_page = result.page
      @reflection_pages = result.pages
      @reflection_total = result.total
    end

    def load_new_reflections
      @reflections_since = reflections_since
      @reflections_since_param = @reflections_since&.iso8601(6) || 'none'
      @new_thread_ids = if @reflections_since
                          @thread_activity.filter_map do |id, activity_at|
                            id if activity_at > @reflections_since
                          end
                        else
                          []
                        end
    end

    def reflections_since
      return nil unless current_reader&.class&.reflections_seen_column?
      return current_reader.reflections_seen_at unless params.key?(:since)
      return nil if params[:since] == 'none'

      Time.iso8601(params[:since].to_s)
    rescue ArgumentError
      current_reader.reflections_seen_at
    end

    def comment_params
      permitted = %i[body track parent_id]
      permitted << :body_format if Comment.body_format_column?
      params.require(:comment).permit(*permitted)
    end

    # Scoped to the reader unless they are an administrator, so an ordinary reader
    # cannot use editing or deletion to discover someone else's reflection.
    def editable_comment
      comments = b270_admin_view? ? Comment.all : current_reader.comments
      comments.find_by(id: params[:id])
    end

    def deletable_comment
      editable_comment
    end
  end
end
