# frozen_string_literal: true

require 'test_helper'
require 'bible270/progress_sync'
require 'bible270/progress_sync/authentication'

if RAILS_LOADED
  class ChronologicalInteroperabilityTest < ActionDispatch::IntegrationTest
    Sync = Bible270::ProgressSync
    SOURCE = 'source-instance'
    SECRET = 's' * 32
    TRACK = 'reading'
    TURBO = { 'Accept' => 'text/vnd.turbo-stream.html' }.freeze

    def setup
      @previous_sync_sources = Bible270.config.progress_sync_sources
      Bible270.config.progress_sync_sources = { SOURCE => { secret: SECRET } }
      clear_engine_tables!
    end

    def teardown
      Bible270.config.progress_sync_sources = @previous_sync_sources
    end

    def test_chronological_composer_rejects_stale_forms_and_snapshots_the_reading
      author = create_reader('author')
      sign_in_as(author)
      old_id = author.participation.id
      get day_path(1)
      assert_select "#new_comment_form input[name='participation_id'][value='#{old_id}']"
      membership = restart(author, chronological::KEY)

      assert_no_difference('Bible270::Comment.count') do
        [{ participation_id: old_id }, {}].each do |form|
          post "#{day_path(1)}/comments", params: form.merge(comment: { body: 'Stale reflection' })
          assert_response :conflict
        end
      end

      day = late_multi_range_day
      get day_path(day)
      assert_select "#new_comment_form[action='#{composer_path(day)}']" do
        assert_select "input[name='participation_id'][value='#{membership.id}']"
        assert_select 'select[name="comment[track]"] option', count: 2
        assert_select 'option[value="reading"]', text: 'Reading'
      end

      assert_no_difference('Bible270::Comment.count') do
        post composer_path(day), params: { comment: { body: 'Wrong track', track: 'family' } }, headers: TURBO
        assert_response :unprocessable_entity
      end
      post composer_path(day), params: { participation_id: membership.id, comment: { body: 'Chronological reflection', track: TRACK } }

      thread = author.comments.sole
      assert_equal chronological::KEY, thread.origin_schedule_key
      assert_equal({ TRACK => chronological.parts_for(day, TRACK) }, JSON.parse(thread.passage_reference_snapshot))
      assert_redirected_to "#{discussion_path(day)}#comment-#{thread.id}"
    end

    def test_shared_feed_links_to_the_original_calendar_while_day_pages_are_plan_specific
      author = create_reader('author')
      viewer = create_reader('viewer')
      legacy_author = create_reader('legacy')
      restart(author, chronological::KEY)
      restart(viewer, Bible270::Mcheyne::KEY)
      restart(legacy_author, '365')
      day = late_multi_range_day
      thread = author.comments.create!(day: day, track: TRACK, body: 'Chronological thread')
      mcheyne = viewer.comments.create!(day: day, track: 'secret', body: 'M’Cheyne thread')
      legacy = legacy_author.comments.create!(day: day, body: 'Bible 270 +95 thread')
      sign_in_as(viewer)

      get day_path(day)
      assert_select '#readings'
      assert_select "#comment-#{mcheyne.id}"
      assert_select "#comment-#{thread.id}, #comment-#{legacy.id}", count: 0

      get "#{mount}/reflections", params: { day: day }
      assert_select "#thread-#{thread.id} .b270-threadday", text: %r{#{Regexp.escape(chronological::NAME)} · Day #{day}} do
        assert_select "a[href='#{discussion_path(day)}']", text: "Day #{day}"
        assert_select 'strong a.b270-reflink' do |links|
          assert_equal chronological.parts_for(day, TRACK), links.map(&:text)
        end
      end
      assert_select "#thread-#{mcheyne.id} .b270-threadday", text: %r{M’Cheyne · Day #{day}}
      assert_select "#thread-#{legacy.id} .b270-threadday", text: %r{Bible 270 \+95 · Day #{day}} do
        assert_select "a[href='#{day_path(day)}?reflection_plan=bible270']", text: "Day #{day}"
      end

      get discussion_path(day)
      assert_response :ok
      assert_select 'h1', text: "#{chronological::NAME} · Day #{day} reflections"
      assert_select "#comment-#{thread.id}"
      assert_select "#comment-#{mcheyne.id}, #comment-#{legacy.id}, #readings, .b270-toggle, #new_comment_form", count: 0
    end

    def test_foreign_discussion_preserves_the_original_context_for_replies_and_likes
      author = create_reader('author')
      viewer = create_reader('viewer')
      restart(author, chronological::KEY)
      day = late_multi_range_day
      thread = author.comments.create!(day: day, track: TRACK, body: 'Before restart')
      restart(author, '270')
      sign_in_as(viewer)

      get day_path(day), params: { reply_to: thread.id }
      assert_response :ok
      assert_select 'h1', text: "#{chronological::NAME} · Day #{day} reflections"
      assert_select '#readings, .b270-toggle', count: 0
      assert_select "#new_comment_form[action='#{composer_path(day)}']" do
        assert_select "input[name='comment[parent_id]'][value='#{thread.id}']"
        assert_select 'option[value="reading"][selected]', text: 'Reading'
      end

      assert_no_difference('Bible270::Comment.count') do
        post composer_path(day), params: { comment: { body: 'New foreign thread' } }
        assert_response :bad_request
      end

      post composer_path(day), params: { comment: { parent_id: thread.id, body: 'A foreign reply' } }
      reply = thread.replies.sole
      assert_equal chronological::KEY, reply.origin_schedule_key
      assert_equal TRACK, reply.track
      assert_equal thread.passage_reference_snapshot, reply.passage_reference_snapshot
      assert_redirected_to "#{discussion_path(day)}#comment-#{reply.id}"
      follow_redirect!
      assert_select "#comment-#{reply.id}"

      post "#{mount}/comments/#{reply.id}/like", params: { liked: '1' }
      assert_redirected_to "#{discussion_path(day)}#comment-#{reply.id}"
      assert reply.reload.liked_by?(viewer)
    end

    def test_chronological_sync_accepts_its_own_fingerprint_and_checks_each_days_reading_parts
      source = restart(create_reader('source'), chronological::KEY)
      target = restart(create_reader('target'), chronological::KEY)
      fingerprint = fingerprint_for(source)
      day = late_multi_range_day
      part = chronological.parts_for(day, TRACK).length - 1
      shorter_day = (1..chronological::DAYS).find { |d| chronological.parts_for(d, TRACK).length <= part }
      assert shorter_day, 'expected a Chronological day with fewer reading parts'
      reading = [day, TRACK, part]

      signed_post('lookup', email: target.reader.email, plan_fingerprint: fingerprint)
      assert_response :ok
      binding = response.parsed_body.slice('reader_id', 'participation_id', 'generation', 'plan_fingerprint')
      assert_equal target.id, binding.fetch('participation_id')
      assert_equal fingerprint, binding.fetch('plan_fingerprint')

      [[shorter_day, TRACK, part], [day, 'family', 0], [chronological::DAYS + 1, TRACK, 0]].each do |invalid|
        signed_post('complete', binding.merge(readings: [reading, invalid]))
        assert_response :conflict
        assert_empty target.checkoffs.reload
      end

      signed_post('complete', binding.merge(readings: [reading]))
      assert_response :ok
      assert_equal({ 'added' => 1, 'existing' => 0 }, response.parsed_body)
      assert_equal [reading], target.checkoffs.reload.pluck(:day, :track, :part)

      signed_post('complete', binding.merge(readings: [reading]))
      assert_response :ok
      assert_equal({ 'added' => 0, 'existing' => 1 }, response.parsed_body)
    end

    def test_chronological_sync_rejects_other_calendars_even_at_the_same_length
      target = restart(create_reader('target'), chronological::KEY)
      mcheyne = restart(create_reader('mcheyne'), Bible270::Mcheyne::KEY)
      plus95 = restart(create_reader('plus95'), '365')
      legacy = restart(create_reader('legacy'), '270')
      assert_equal target.plan_days, mcheyne.plan_days
      assert_equal target.plan_days, plus95.plan_days

      [mcheyne, plus95, legacy].each do |other|
        assert_sync_mismatch(target, fingerprint_for(other))
        assert_sync_mismatch(other, fingerprint_for(target))
      end
    end

  private

    def chronological = Bible270::Chronological
    def mount = Bible270.config.mount_at.chomp('/')
    def day_path(day) = "#{mount}/day/#{day}"
    def discussion_path(day) = "#{day_path(day)}?reflection_plan=#{chronological::KEY}"
    def composer_path(day) = "#{day_path(day)}/comments?reflection_plan=#{chronological::KEY}"

    def late_multi_range_day
      day = ((Bible270::Plan::DAYS + 1)..chronological::DAYS).find { |d| chronological.parts_for(d, TRACK).length > 1 }
      assert day, 'expected a Chronological day after day 270 with multiple reading parts'
      day
    end

    def create_reader(name)
      email = "#{name}@example.org"
      Bible270::Reader.create!(provider: 'email', uid: email, email: email, display_name: name.capitalize)
    end

    def restart(reader, choice)
      reader.restart_personal_plan!(choice, expected_participation_id: reader.participation.id)
    end

    def sign_in_as(reader)
      _record, token = Bible270::SignInToken.issue!(reader.email)
      get "#{mount}/sign_in/email/#{token}"
    end

    def fingerprint_for(membership)
      Sync.fingerprint(schedule: membership.schedule, days: membership.plan_days)
    end

    def assert_sync_mismatch(target, foreign_fingerprint)
      signed_post('lookup', email: target.reader.email, plan_fingerprint: foreign_fingerprint)
      assert_response :conflict

      # A valid reading on the target must not bypass the fingerprint check.
      day = target.plan_days
      track = target.schedule.present_tracks(day).first
      assert target.schedule.valid_part?(day, track, 0)
      signed_post('complete', reader_id: target.reader_id, participation_id: target.id, generation: target.progress_sync_generation,
                              plan_fingerprint: foreign_fingerprint, readings: [[day, track, 0]])
      assert_response :conflict
      assert_empty target.checkoffs.reload
    end

    def signed_post(action, payload)
      path = "#{mount}/progress-sync/#{action}"
      body = JSON.generate(payload)
      headers = Sync::Authentication.headers(secret: SECRET, source: SOURCE, method: 'POST', path: path, body: body)
      post path, params: body, headers: headers.merge('Content-Type' => 'application/json')
    end
  end
end
