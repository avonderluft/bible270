# frozen_string_literal: true

require 'test_helper'
require 'bible270/progress_sync'

if RAILS_LOADED
  class FixedGroupScheduleBrowsingTest < ActionDispatch::IntegrationTest
    Plan = Bible270::Plan
    PlanRun = Bible270::PlanRun
    Chronological = Bible270::Chronological
    Mcheyne = Bible270::Mcheyne
    Sync = Bible270::ProgressSync
    START_DATE = Date.new(2026, 1, 1)

    def setup
      clear_engine_tables!
    end

    def test_browsing_without_a_run_does_not_create_one
      assert_no_difference('Bible270::PlanRun.count') do
        get day_path(1)
        assert_response :success
        assert_select '#reading_1_ot'
        assert_equal Sync.fingerprint(days: Plan::DAYS), Sync.fingerprint
      end
    end

    def test_visitor_browses_the_fixed_group_readings_and_calendar_through_the_last_day
      fixed_run!(Chronological)

      get "#{mount}/"
      assert_response :success
      assert_select 'h1', text: %r{#{Chronological::NAME}}
      assert_select ".b270-grid a[href='#{day_path(1)}'][title='Genesis 1-3']"
      assert_select ".b270-grid a[href='#{day_path(365)}'][title='Revelation 19-22']"

      get day_path(Chronological::DAYS)
      assert_response :success
      assert_select '.b270-dayhead .k', text: "#{Chronological::NAME} · Day 365"
      assert_select '.b270-dayhead .date', text: calendar_date(START_DATE + 364)
      assert_select '#reading_365_reading .b270-ref a', text: 'Revelation 19-22'
      assert_select '.b270-daynav button[aria-label="Next day unavailable"][disabled]'
      assert_select 'form[data-b270-checkoff]', count: 0

      get day_path(Chronological::DAYS + 1)
      assert_redirected_to "#{mount}/"
    end

    def test_reader_without_membership_can_post_a_fixed_reflection_that_visitors_can_read
      reader = create_reader
      legacy = reader.comments.create!(day: 1, track: 'nt', body: 'Earlier Bible 270 reflection')
      reader.participation.destroy!
      fixed_run!(Mcheyne)
      sign_in_as(reader)

      get day_path(1)
      assert_response :success
      assert_select '.b270-dayhead .date', text: calendar_date(START_DATE)
      assert_select '#reading_1_family'
      assert_select 'form[data-b270-checkoff]', count: 0
      assert_select "#new_comment_form[action='#{day_path(1)}/comments?reflection_plan=#{Mcheyne::KEY}']" do
        assert_select 'option[value="family"]', text: 'Morning'
        assert_select 'option[value="nt"]', count: 0
      end

      post "#{day_path(1)}/comments", params: {
        reflection_plan: Mcheyne::KEY, comment: { track: 'family', body: 'Fixed group reflection' }
      }
      reflection = reader.comments.find_by!(body: 'Fixed group reflection')
      assert_equal Mcheyne::KEY, reflection.origin_schedule_key
      assert_equal Mcheyne.parts_for(1, 'family'), reflection.origin_references
      assert_redirected_to "#{day_path(1)}?reflection_plan=#{Mcheyne::KEY}#comment-#{reflection.id}"
      assert_nil reader.reload.participation
      get "#{mount}/progress"
      assert_select '.b270-progress-heading h1', text: 'Your M’Cheyne reading journey'
      assert_select '.b270-tracks .lab', text: 'Morning'
      get "#{mount}/progress/print"
      assert_select '#checklist-title', text: 'M’Cheyne reading checklist'

      reset!
      get "#{mount}/"
      assert_select ".b270-grid a.talk[href='#{day_path(1)}']"
      get day_path(1)
      assert_response :success
      assert_select "#comment-#{reflection.id}"
      assert_select "#comment-#{legacy.id}", count: 0

      get "#{mount}/reflections", params: { day: 1 }
      assert_response :success
      assert_select "#thread-#{reflection.id} a[href='#{day_path(1)}?reflection_plan=#{Mcheyne::KEY}']", text: 'Day 1'
      assert_select "#thread-#{legacy.id} a[href='#{day_path(1)}?reflection_plan=bible270']", text: 'Day 1'

      get day_path(1), params: { reflection_plan: 'bible270' }
      assert_response :success
      assert_select "#comment-#{legacy.id}"
      assert_select '#readings', count: 0
    end

    def test_alumnus_browses_the_archived_schedule_and_calendar
      previous_start = START_DATE - 30
      Bible270::Setting.set_run_start_date!(previous_start)
      reader = create_reader
      fixed_run!(Chronological)
      sign_in_as(reader)
      assert reader.reload.alumni?

      get day_path(Plan::DAYS)
      assert_response :success
      assert_select '.b270-dayhead .k', text: 'Day 270'
      assert_select '.b270-dayhead .date', text: calendar_date(previous_start + 269)
      assert_select '#readings .b270-reading.ot'
      assert_select '.b270-daynav button[aria-label="Next day unavailable"][disabled]'
    end

    def test_unbound_sync_lookup_uses_the_fixed_schedule_but_explicit_legacy_fingerprints_stay_legacy
      base = Sync.fingerprint(days: Plan::DAYS)
      extended = Sync.fingerprint(days: Plan::EXTENDED_DAYS)
      fixed_run!(Mcheyne)
      digest = Sync.fingerprint(schedule: Mcheyne)

      assert_equal digest, Sync.fingerprint
      assert_equal base, Sync.fingerprint(schedule: Plan)
      assert_equal extended, Sync.fingerprint(days: Mcheyne::DAYS)
      assert_equal Plan::EXTENDED_DAYS, Sync.fingerprint_days(extended)
      assert_equal Mcheyne::DAYS, Sync.fingerprint_days(digest, schedule: Mcheyne)
      assert_nil Sync.fingerprint_days(digest)
      assert_nil Sync.fingerprint_days(extended, schedule: Mcheyne)

      config = Bible270.config.dup
      config.progress_sync_instance_id = 'source-instance'
      config.progress_sync_destinations = { 'church' => { url: 'https://church.example/bible', secret: 's' * 32 } }
      Bible270.stub(:config, config) do
        client = Sync::Client.new('church')
        client.stub(:post, method(:echo_lookup)) do
          assert_equal digest, client.lookup('reader@example.org').fetch('plan_fingerprint')
          assert_equal extended, client.lookup('reader@example.org', plan_fingerprint: extended).fetch('plan_fingerprint')
        end
      end
    end

  private

    def mount = Bible270.config.mount_at.chomp('/')
    def day_path(day) = "#{mount}/day/#{day}"
    def calendar_date(date) = date.strftime('%A, %B %-d, %Y')

    def fixed_run!(schedule)
      PlanRun.restart!(start_date: START_DATE, expected_run_id: PlanRun.current.id, schedule_key: schedule::KEY)
    end

    def create_reader
      email = 'reader@example.org'
      Bible270::Reader.create!(provider: 'email', uid: email, email: email, display_name: 'Reader')
    end

    def sign_in_as(reader)
      _record, raw = Bible270::SignInToken.issue!(reader.email)
      get "#{mount}/sign_in/email/#{raw}"
    end

    def echo_lookup(action, payload)
      assert_equal 'lookup', action
      { 'reader_id' => 12, 'participation_id' => 34, 'generation' => 0, 'name' => 'Remote Reader',
        'email' => payload.fetch(:email), 'plan_fingerprint' => payload.fetch(:plan_fingerprint) }
    end
  end
end
