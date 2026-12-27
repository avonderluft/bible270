# frozen_string_literal: true

require 'test_helper'

if RAILS_LOADED
  class CrossPlanReflectionsTest < ActionDispatch::IntegrationTest
    TURBO = { 'Accept' => 'text/vnd.turbo-stream.html' }.freeze

    def setup
      needs_rails!
      clear_engine_tables!
      @author = create_reader('author')
      @viewer = create_reader('viewer')
      @author.restart_personal_plan!('mcheyne', expected_participation_id: @author.participation.id)
    end

    def test_create_uses_the_authors_schedule_and_snapshots_passages
      sign_in_as(@author)
      get day_path
      assert_select '#new_comment_form select[name="comment[track]"]' do
        assert_select 'option[value="family"]', text: 'Morning'
        assert_select 'option[value="secret"]', text: 'Evening'
        assert_select 'option[value="ot"]', count: 0
      end

      assert_no_difference('Bible270::Comment.count') do
        post "#{day_path}/comments?reflection_plan=mcheyne", params: { comment: { body: 'Wrong plan track', track: 'ot' } }, headers: TURBO
        assert_response :unprocessable_entity
      end
      post "#{day_path}/comments?reflection_plan=mcheyne", params: {
        participation_id: @author.participation.id,
        comment: { body: 'Family reading', track: 'family', schedule_key: 'bible270',
                   passage_reference_snapshot: '{"family":["Not the schedule"]}' }
      }

      thread = @author.comments.sole
      assert_equal 'mcheyne', thread.schedule_key
      assert_equal Bible270::Mcheyne.parts_for(1, 'family'), thread.origin_references
      assert_equal %w[family secret], JSON.parse(thread.passage_reference_snapshot).keys
      assert_redirected_to "#{day_path}?reflection_plan=mcheyne#comment-#{thread.id}"
    end

    def test_the_archive_is_global_but_each_day_shows_only_its_own_schedule
      mcheyne = @author.comments.create!(day: 1, track: 'secret', body: 'M’Cheyne reflection')
      legacy = @viewer.comments.create!(day: 1, track: 'nt', body: 'Bible 270 reflection')

      get "#{mount}/reflections", params: { day: 1 }
      assert_select "#thread-#{mcheyne.id} .b270-threadday", text: %r{M’Cheyne.*Day 1}m do
        assert_select "a[href='#{day_path}?reflection_plan=mcheyne']", text: 'Day 1'
        assert_select 'strong a.b270-reflink', text: mcheyne.origin_references.first
      end
      assert_select "#thread-#{legacy.id} .b270-threadday", text: %r{Bible 270.*Day 1}m do
        assert_select "a[href='#{day_path}']", text: 'Day 1'
      end
      get day_path
      assert_select "#comment-#{legacy.id}"
      assert_select "#comment-#{mcheyne.id}", count: 0

      sign_in_as(@author)
      get day_path
      assert_select '#readings'
      assert_select "#comment-#{mcheyne.id}"
      assert_select "#comment-#{legacy.id}", count: 0
      get day_path, params: { reflection_plan: 'bible270' }
      assert_select "#comment-#{legacy.id}"
      assert_select "#comment-#{mcheyne.id}, #readings, #new_comment_form", count: 0
    end

    def test_cross_plan_discussions_allow_replies_and_likes_but_not_new_threads
      thread = @author.comments.create!(day: 1, track: 'secret', body: 'M’Cheyne reflection')
      sign_in_as(@viewer)
      get day_path, params: { reflection_plan: 'mcheyne', reply_to: thread.id }
      assert_select "#comment-#{thread.id}"
      assert_select '#readings, .b270-toggle', count: 0
      assert_select "#new_comment_form[action='#{day_path}/comments?reflection_plan=mcheyne']" do
        assert_select "input[name='comment[parent_id]'][value='#{thread.id}']"
        assert_select "option[value='secret'][selected]"
      end
      assert_no_difference('Bible270::Comment.count') do
        post "#{day_path}/comments?reflection_plan=mcheyne", params: { comment: { body: 'New foreign thread' } }
        assert_response :bad_request
      end

      post "#{day_path}/comments?reflection_plan=mcheyne", params: { comment: { body: 'A reply', parent_id: thread.id } }
      reply = thread.replies.sole
      assert_equal 'mcheyne', reply.schedule_key
      assert_equal thread.passage_reference_snapshot, reply.passage_reference_snapshot
      assert_equal thread.origin_references, reply.origin_references
      assert_redirected_to "#{day_path}?reflection_plan=mcheyne#comment-#{reply.id}"
      follow_redirect!
      assert_select "#comment-#{reply.id}"

      post "#{mount}/comments/#{reply.id}/like", params: { liked: '1' }
      assert_redirected_to "#{day_path}?reflection_plan=mcheyne#comment-#{reply.id}"

      post "#{day_path}/comments?reflection_plan=mcheyne", params: { comment: { body: 'Whole-day reply', parent_id: thread.id, track: '' } }
      assert_nil thread.replies.find_by!(body: 'Whole-day reply').track
    end

    def test_legacy_composer_cannot_post_a_reflection_to_mcheyne_after_restart
      sign_in_as(@viewer)
      get day_path
      old_id = @viewer.participation.id
      assert_select "#new_comment_form input[name='participation_id'][value='#{old_id}']"
      @viewer.restart_personal_plan!('mcheyne', expected_participation_id: old_id)

      assert_no_difference('Bible270::Comment.count') do
        [{ participation_id: old_id }, {}].each do |form|
          post "#{day_path}/comments", params: form.merge(comment: { body: 'Stale composer', track: '' })
          assert_response :conflict
        end
      end
    end

    def test_a_personal_restart_does_not_reinterpret_old_reflections_or_stale_composers
      thread = @author.comments.create!(day: 1, track: 'family', body: 'Before restart')
      snapshot = thread.passage_reference_snapshot
      @author.restart_personal_plan!('270', expected_participation_id: @author.participation.id)
      sign_in_as(@author)

      assert_equal 'bible270', @author.schedule_key
      assert_no_difference('Bible270::Comment.count') do
        post "#{day_path}/comments?reflection_plan=mcheyne", params: { comment: { body: 'Stale composer' } }
        assert_response :bad_request
      end
      get day_path, params: { reflection_plan: 'mcheyne', edit: thread.id }
      assert_select '.b270-editform option[value="secret"]', text: 'Evening'
      assert_select '.b270-editform option[value="pp"]', count: 0
      patch "#{mount}/comments/#{thread.id}", params: { comment: { body: 'After restart', track: 'secret' } }
      assert_redirected_to "#{day_path}?reflection_plan=mcheyne#comment-#{thread.id}"
      assert_equal snapshot, thread.reload.passage_reference_snapshot
      assert_equal Bible270::Mcheyne.parts_for(1, 'secret'), thread.origin_references
    end

    def test_restarts_separate_new_threads_drafts_but_keep_reply_drafts_with_their_thread
      legacy = create_reader('legacy').comments.create!(day: 1, body: 'Bible 270 thread')
      sign_in_as(@viewer)
      get day_path
      original_root_key = draft_key
      get day_path, params: { reply_to: legacy.id }
      reply_key = draft_key

      @viewer.restart_personal_plan!('270', expected_participation_id: @viewer.participation.id)
      get day_path
      refute_equal original_root_key, draft_key
      assert_includes draft_key, "attempt-#{@viewer.participation.id}"
      get day_path, params: { reply_to: legacy.id }
      assert_equal reply_key, draft_key

      reply_params = { comment: { parent_id: legacy.id, body: 'A same-plan reply' } }
      post "#{day_path}/comments?reflection_plan=bible270", params: reply_params, headers: TURBO
      assert_select 'turbo-stream[target="new_comment_form"]' do
        assert_select "form[data-b270-draft-posted='true'][data-b270-draft-key='#{reply_key}']"
      end

      @viewer.restart_personal_plan!('mcheyne', expected_participation_id: @viewer.participation.id)
      get day_path, params: { reply_to: legacy.id }
      assert_select "#comment-#{legacy.id}"
      assert_select '#readings, .b270-toggle', count: 0
      assert_equal reply_key, draft_key
      assert_select "#new_comment_form[action='#{day_path}/comments?reflection_plan=bible270']"
    end

    def test_legacy_rows_keep_plus95_passages_without_a_snapshot
      Bible270::PlanRun.current.update!(plus95_enabled: true)
      day = 273
      legacy = @viewer.comments.create!(day: day, track: 'ep', body: 'Old Plus95 reflection')
      legacy.update_column(:passage_reference_snapshot, nil)
      Bible270::PlanRun.current.update!(plus95_enabled: false)
      legacy.reload

      assert_equal 'Bible 270 +95', legacy.origin_plan_label
      assert_equal Bible270::Plan.parts_for(day, 'ep'), legacy.origin_references
      sign_in_as(@author)
      get "#{mount}/reflections"
      assert_select "#thread-#{legacy.id} .b270-threadday" do
        assert_select "a[href='#{day_path(day)}?reflection_plan=bible270']", text: "Day #{day}"
      end
    end

    def test_legacy_two_track_plus95_reflections_do_not_claim_passages_from_the_new_schedule
      Bible270::PlanRun.current.update!(plus95_enabled: true)
      day = 271
      legacy = @viewer.comments.create!(day: day, body: 'Original NT reflection')
      legacy.update_columns(track: 'nt', passage_reference_snapshot: nil)

      assert_empty legacy.origin_references
      assert legacy.update(body: 'Edited original NT reflection')
      get "#{mount}/reflections"
      assert_select "#thread-#{legacy.id} .b270-threadday", text: %r{Original passages not recorded}
      assert_select "#thread-#{legacy.id} a.b270-reflink", count: 0
    end

    def test_bible270_still_works_before_the_reflection_origin_migration
      model = Bible270::Comment
      previous_ignored_columns = model.ignored_columns
      model.ignored_columns += %w[schedule_key passage_reference_snapshot]
      legacy = @viewer.comments.create!(day: 1, track: 'nt', body: 'Original reflection')

      assert_equal [legacy.id], model.for_schedule('bible270').ids
      assert_empty model.for_schedule('mcheyne')
      assert_equal [Bible270::Plan.readings_for(1).fetch('nt')], legacy.origin_references
      assert_raises(ActiveRecord::RecordInvalid) { @author.comments.create!(day: 1, body: 'No origin columns') }
    ensure
      model.ignored_columns = previous_ignored_columns
    end

    def test_hidden_threads_are_not_opened_by_foreign_links_or_interactions
      thread = @author.comments.create!(day: 1, body: 'Hidden M’Cheyne reflection')
      reply = @viewer.comments.create!(day: 1, parent: thread, body: 'Reply under hidden parent')
      thread.hide!
      sign_in_as(@viewer)

      get "#{mount}/reflections"
      assert_select "#thread-#{thread.id}, #comment-#{reply.id}", count: 0
      get day_path, params: { reflection_plan: 'mcheyne', reply_to: thread.id }
      assert_redirected_to "#{mount}/"
      assert_no_difference('Bible270::Comment.count') do
        post "#{day_path}/comments?reflection_plan=mcheyne", params: { comment: { body: 'Hidden reply', parent_id: thread.id } }
        assert_response :bad_request
      end
      assert_no_difference('Bible270::Like.count') do
        post "#{mount}/comments/#{reply.id}/like", params: { liked: '1' }
        assert_response :not_found
      end
    end

    def test_reflection_notices_link_to_the_original_schedule
      previous_host = Bible270.config.mailer_host
      previous_notifications = Bible270.config.mention_notifications
      Bible270.config.mailer_host = 'example.com'
      Bible270.config.mention_notifications = true
      @viewer.update_comment_notification_level!('all')
      thread = @author.comments.create!(day: 1, track: 'family', body: 'A reflection')
      message = Bible270::NoticeMailer.comment_posted(comment_id: thread.id, reader_ids: [@viewer.id])

      assert_includes message.text_part.body.decoded, 'M’Cheyne · Day 1'
      assert_includes message.text_part.body.decoded, "#{day_path}?reflection_plan=mcheyne#comment-#{thread.id}"
      assert_includes message.text_part.body.decoded, thread.origin_references.first
    ensure
      Bible270.config.mailer_host = previous_host
      Bible270.config.mention_notifications = previous_notifications
    end

  private

    def mount = Bible270.config.mount_at.chomp('/')
    def day_path(day = 1) = "#{mount}/day/#{day}"

    def draft_key = css_select('#new_comment_form').first['data-b270-draft-key']

    def create_reader(name)
      email = "#{name}@example.org"
      Bible270::Reader.create!(provider: 'email', uid: email, email: email, display_name: name.capitalize)
    end

    def sign_in_as(reader)
      _record, raw = Bible270::SignInToken.issue!(reader.email)
      get "#{mount}/sign_in/email/#{raw}"
    end
  end
end
