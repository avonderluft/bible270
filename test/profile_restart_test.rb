# frozen_string_literal: true

require 'test_helper'

if RAILS_LOADED
  class ProfileRestartTest < ActionDispatch::IntegrationTest
    def setup
      needs_rails!
      clear_engine_tables!
      freeze_time
      @previous_config = %i[start_date allow_reader_start_date].to_h do |key|
        [key, Bible270.config.public_send(key)]
      end
      @today = Bible270.today
      Bible270.config.start_date = @today - 20
      Bible270.config.allow_reader_start_date = false
      @shared_start = @today - 10
      Bible270::Setting.set_run_start_date!(@shared_start)
      @reader = create_reader('Pat')
      @other = create_reader('Sam')
      @run = Bible270::PlanRun.current
      @old_attempt = @reader.participation
    end

    def teardown
      @previous_config&.each { |key, value| Bible270.config.public_send("#{key}=", value) }
    end

    def test_form_requires_a_plan_choice_and_unchecked_confirmation
      sign_in
      get profile_path

      assert_response :success
      assert_select restart_form do
        assert_select "input[name='expected_participation_id'][type='hidden'][value='#{@old_attempt.id}']"
        assert_select '.b270-restart-plan .b270-select-wrap:not(.b270-select-wrap--full) > select[name="plan_length"][required][aria-describedby="b270-restart-descriptions"]' do |selects|
          values = selects.first.css('option').map { |option| option['value'] }
          assert_equal ['', '270', '365', 'mcheyne', 'chronological', 'thematic'], values
          assert_select 'option[selected]:not([value=""])', count: 0
        end
        assert_select '.b270-restart-plan #b270-restart-descriptions' do
          assert_select 'dt', text: 'Bible 270:'
          assert_select 'dd', text: 'Read the entire Bible in 9 months.'
          assert_select 'dt', text: 'Plus95:'
          assert_select 'dd', text: 'Bible270, then another time through the New Testament, Psalms and Proverbs, in 1 year.'
          assert_select 'dt', text: 'M’Cheyne:'
          assert_select 'dd', text: 'Read the Old Testament once and the New Testament and Psalms twice, in 1 year.'
        end
        assert_select 'input[name="confirm_restart"][type="checkbox"][value="1"][required]:not([checked]) + span', text: 'Yes, restart my plan now'
      end
    end

    def test_bible270_starts_today_even_when_the_site_calendar_is_pinned
      @run.update!(plus95_enabled: true)
      sign_in
      post restart_path, params: restart_params('270')

      current_attempt = assert_restarted(270)
      assert_equal @today, current_attempt.started_on
      assert_equal @today, @reader.effective_start_date
      assert_equal 1, @reader.today_day
      assert_equal @shared_start, Bible270::Setting.run_start_date
      assert_equal @shared_start, @other.reload.effective_start_date
      assert @run.reload.plus95_enabled?

      follow_redirect!
      assert_select ".b270-grid a.now[href='#{mount}/day/1']", text: '1'
    end

    def test_plus95_keeps_read_only_progress_and_reflections_without_affecting_other_readers
      @reader.mark_day_complete!(1)
      @other.mark_day_complete!(2)
      reflection = @reader.comments.create!(day: 1, body: 'Remember this reflection.')
      old_checkoffs = @old_attempt.checkoffs.order(:id).map(&:attributes)
      other_attempt = @other.participation
      other_checkoff_ids = other_attempt.checkoffs.order(:id).ids
      sign_in

      assert_no_difference('Bible270::PlanRun.count') do
        post restart_path, params: restart_params('365').merge(reader_id: @other.id, id: @other.id)
      end

      assert_restarted(365)
      refute @run.reload.plus95_enabled?
      refute @old_attempt.reload.active?
      assert_equal @shared_start, @old_attempt.effective_start_date
      assert_raises(Bible270::Participation::ArchivedProgress) { @old_attempt.ensure_writable! }
      assert_equal old_checkoffs, @old_attempt.checkoffs.order(:id).map(&:attributes)
      assert_equal other_attempt.attributes, @other.reload.participation.attributes
      assert_equal other_checkoff_ids, @other.checkoffs.order(:id).ids
      assert_equal [reflection.id], @reader.comments.ids

      get "#{mount}/progress"
      assert_response :success
      assert_includes response.body, 'Remember this reflection.'

      Bible270::PlanRun.update_plus95!(enabled: true, expected_run_id: @run.id)
      Bible270::Setting.set_run_start_date!(@today - 5)
      assert_equal 270, @old_attempt.reload.plan_days
      assert_equal @shared_start, @old_attempt.effective_start_date
      assert_equal old_checkoffs, @old_attempt.checkoffs.order(:id).map(&:attributes)
    end

    def test_other_readers_see_the_new_attempt_and_a_separate_previous_completion
      completed_at = Time.current - 1.day
      rows = (1..Bible270::Plan::DAYS).flat_map do |day|
        Bible270::Plan.present_tracks(day).flat_map do |track|
          Array.new(Bible270::Plan.part_count(day, track)) do |part|
            { reader_id: @reader.id, participation_id: @old_attempt.id, day: day, track: track, part: part,
              created_at: completed_at, updated_at: completed_at }
          end
        end
      end
      Bible270::Checkoff.insert_all!(rows)
      @reader.comments.create!(day: 1, body: 'Reflection from the earlier attempt.')
      viewer = open_session
      _record, token = Bible270::SignInToken.issue!(@other.email)
      viewer.get "#{mount}/sign_in/email/#{token}"
      public_profile = "#{mount}/readers/#{@reader.id}"
      viewer.get public_profile
      viewer.assert_select '.b270-reader-current-progress', text: %r{270 of 270 days complete}
      viewer.assert_select '.b270-past-completions', count: 0

      sign_in
      post restart_path, params: restart_params('365')
      assert_restarted(365)
      assert_equal rows.size, @old_attempt.reload.checkoffs.count
      start = @today.iso8601
      finish = (@today - 1).iso8601
      viewer.get public_profile
      viewer.assert_select '.b270-reader-current-progress', text: %r{Current plan: Bible 270 \+95 · 0 of 365 days complete}
      viewer.assert_select ".b270-reader-current-progress time[datetime='#{start}']"
      viewer.assert_select '.b270-grid .b270-cell.complete, .b270-grid .b270-cell.partial', count: 0
      viewer.assert_select '.b270-grid .b270-cell.talk', text: '1'
      viewer.assert_select '.b270-gridnote', text: %r{not check-offs}
      viewer.assert_select '.b270-cbody', text: 'Reflection from the earlier attempt.'
      viewer.assert_select ".b270-past-completions time[datetime='#{finish}']"

      viewer.get "#{mount}/community"
      viewer.assert_select '.b270-bar[aria-valuemax="365"][aria-valuenow="0"]', count: 1
      viewer.assert_select ".b270-community-reader-details .b270-community-plan + time[datetime='#{start}']"
      viewer.assert_select '.b270-community-completion', count: 0
      viewer.assert_select '.b270-past-completions', text: %r{Previously completed Bible 270}
      viewer.assert_select ".b270-past-completions time[datetime='#{finish}']"

      @reader.mark_day_complete!(2)
      viewer.get public_profile
      viewer.assert_select '.b270-grid .b270-cell.complete', count: 1, text: '2'
      viewer.get "#{mount}/community"
      viewer.assert_select '.b270-bar[aria-valuemax="365"][aria-valuenow="1"]', count: 1
      viewer.assert_select ".b270-past-completions time[datetime='#{finish}']"
    end

    def test_replayed_form_cannot_restart_the_new_attempt
      sign_in
      old_form = restart_params('270')
      post restart_path, params: old_form
      current_attempt = assert_restarted(270)
      @reader.mark_day_complete!(1)

      assert_restart_rejected(old_form, alert: %r{plan changed})
      assert_equal current_attempt.id, @reader.reload.participation.id
      assert @reader.day_complete?(1)
    end

    def test_mcheyne_starts_today_and_plus95_cannot_change_its_readings
      @run.update!(plus95_enabled: true)
      @reader.mark_day_complete!(271)
      sign_in
      post restart_path, params: restart_params('mcheyne')

      current_attempt = assert_restarted(365)
      assert_equal 'mcheyne', current_attempt.schedule_key
      assert_equal 1, @reader.today_day
      assert_equal 'bible270', @old_attempt.reload.schedule_key
      assert_equal 365, @old_attempt.plan_days
      assert_equal [271], @old_attempt.checkoffs.distinct.pluck(:day)
      assert_raises(Bible270::Participation::InvalidPlanLength) do
        @reader.update_plus95_override!('0', expected_participation_id: current_attempt.id)
      end
      assert_raises(ActiveRecord::RecordInvalid) { current_attempt.update!(schedule_key: 'bible270') }

      Bible270::PlanRun.update_plus95!(enabled: false, expected_run_id: @run.id)
      assert_equal 365, @old_attempt.reload.plan_days
      assert_equal 365, current_attempt.reload.plan_days
      post restart_path, params: restart_params('270').merge(expected_participation_id: current_attempt.id)
      assert_equal 'bible270', assert_restarted(270).schedule_key
      assert_equal 'mcheyne', current_attempt.reload.schedule_key
      assert current_attempt.alumni?
    end

    def test_missing_schedule_column_hides_mcheyne_and_rejects_direct_submissions
      without_participation_columns('schedule_key') do
        sign_in
        get profile_path
        assert_response :success
        assert_select restart_form do
          assert_select 'option[value="270"]'
          assert_select 'option[value="mcheyne"], option[value="chronological"]', count: 0
        end
        assert_restart_rejected(restart_params('mcheyne'), alert: %r{database})
        assert_restart_rejected(restart_params('chronological'), alert: %r{database})
      end
    end

    def test_old_checkoff_forms_cannot_write_to_either_attempt
      sign_in
      @reader.mark_day_complete!(1)
      old_checkoff_ids = @old_attempt.checkoffs.ids.sort
      get "#{mount}/day/1"
      assert_response :success
      assert_select "form[action='#{mount}/day/1/toggle/ot/0'] input[name='participation_id'][value='#{@old_attempt.id}']"

      post restart_path, params: restart_params('270')
      current_attempt = assert_restarted(270)
      path = "#{mount}/day/1/toggle/ot/0"
      [@old_attempt.id, nil].each do |id|
        post path, params: { checked: '1', participation_id: id }.compact,
                   headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
        assert_response :conflict
      end
      post path, params: { checked: '0', participation_id: @old_attempt.id }
      assert_redirected_to "#{mount}/day/1"
      assert_match(%r{plan changed}, flash[:alert])
      assert_empty current_attempt.checkoffs
      assert_equal old_checkoff_ids, @old_attempt.checkoffs.ids.sort

      post path, params: { checked: '1', participation_id: current_attempt.id }
      assert_redirected_to "#{mount}/day/1"
      assert_equal [current_attempt.id], @reader.checkoffs.pluck(:participation_id)
    end

    def test_invalid_or_missing_fields_cannot_restart_the_plan
      sign_in
      params = restart_params('270')
      [params.except(:plan_length), params.merge(plan_length: 'default'), params.merge(plan_length: ['270'])].each do |invalid|
        assert_restart_rejected(invalid, alert: %r{plan length})
      end
      assert_restart_rejected(params.except(:expected_participation_id), alert: %r{plan changed})
      assert_restart_rejected(params.merge(expected_participation_id: @other.participation.id, reader_id: @other.id), alert: %r{plan changed})
      assert_equal @old_attempt.id, @reader.reload.participation.id
      assert @old_attempt.reload.active?
    end

    def test_restart_requires_explicit_confirmation_even_if_the_browser_check_is_bypassed
      sign_in
      params = restart_params('270')
      assert_restart_rejected(params.except(:confirm_restart), alert: %r{Confirm})
      assert_restart_rejected(params.merge(confirm_restart: '0'), alert: %r{Confirm})
      assert @old_attempt.reload.active?
    end

    def test_visitors_cannot_restart_and_are_sent_to_sign_in_with_profile_as_origin
      assert_no_difference('Bible270::Participation.count') do
        post restart_path, params: restart_params('365').merge(reader_id: @reader.id)
      end

      assert_response :see_other
      location = URI.parse(response.location)
      assert_equal "#{mount}/sign_in", location.path
      assert_equal profile_path, Rack::Utils.parse_query(location.query).fetch('origin')
      assert @old_attempt.reload.active?
    end

    def test_alumni_cannot_see_or_submit_the_restart_form
      @reader.archive!
      sign_in
      get profile_path
      assert_response :success
      assert_select restart_form, count: 0

      assert_restart_rejected(restart_params('270'), alert: %r{Only active readers})
      refute @old_attempt.reload.active?
    end

    def test_missing_restart_migration_hides_the_form_and_rejects_submissions
      without_participation_columns('attempt', 'personal_restart') do
        sign_in
        get profile_path
        assert_response :success
        assert_select restart_form, count: 0
        assert_restart_rejected(restart_params('270'), alert: %r{database})
      end
    end

    def test_missing_plus95_column_still_allows_bible270_if_the_run_is_270_days
      without_participation_columns('plus95_override') do
        sign_in
        get profile_path
        assert_response :success
        assert_select restart_form do
          assert_select 'option[value="270"]'
          assert_select 'option[value="365"]', count: 0
          assert_select '#b270-restart-descriptions dt', count: 1, text: 'Bible 270:'
          assert_select 'option[value="mcheyne"]'
        end
        assert_restart_rejected(restart_params('365'))
        post restart_path, params: restart_params('270')
        assert_restarted(270)
      end
    end

    def test_missing_plus95_column_only_allows_fixed_schedules_when_run_defaults_to_365_days
      @run.update!(plus95_enabled: true)
      without_participation_columns('plus95_override') do
        sign_in
        get profile_path
        assert_response :success
        assert_select restart_form do
          assert_select 'option[value="mcheyne"]'
          assert_select 'option[value="270"], option[value="365"]', count: 0
        end
        assert_restart_rejected(restart_params('270'), alert: %r{database})
        assert_restart_rejected(restart_params('365'), alert: %r{database})
        assert @old_attempt.reload.active?
        assert_equal 365, @old_attempt.plan_days
      end
    end

  private

    def mount = Bible270.config.mount_at.chomp('/')
    def profile_path = "#{mount}/profile"
    def restart_path = "#{profile_path}/restart"
    def restart_form = "form[action='#{restart_path}'][method='post']"

    def restart_params(choice)
      { plan_length: choice, expected_participation_id: @old_attempt.id, confirm_restart: '1' }
    end

    def create_reader(name)
      email = "#{name.downcase}@profile-restart.example.org"
      Bible270::Reader.create!(provider: 'email', uid: email, email: email, display_name: "#{name} Reader")
    end

    def sign_in
      _record, token = Bible270::SignInToken.issue!(@reader.email)
      get "#{mount}/sign_in/email/#{token}"
    end

    def assert_restarted(days)
      assert_response :see_other
      assert_redirected_to profile_path
      assert_match(%r{Day 1}, flash[:notice])
      current_attempt = @reader.reload.reload_progress.participation
      refute_equal @old_attempt.id, current_attempt.id
      assert_equal @run.id, current_attempt.plan_run_id
      assert current_attempt.active?
      assert_equal days, @reader.plan_days
      assert_empty @reader.checkoffs
      current_attempt
    end

    def assert_restart_rejected(params, alert: %r{.})
      assert_no_difference('Bible270::Participation.count') do
        post restart_path, params: params
      end
      assert_response :see_other
      assert_redirected_to profile_path
      assert_match alert, flash[:alert]
    end

    def without_participation_columns(*columns)
      model = Bible270::Participation
      saved_columns = model.ignored_columns
      model.ignored_columns += columns
      model.reset_column_information
      yield
    ensure
      model.ignored_columns = saved_columns
      model.reset_column_information
    end
  end
end
