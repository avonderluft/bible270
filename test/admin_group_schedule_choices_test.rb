# frozen_string_literal: true

require_relative 'support/admin_runs_test_case'

if RAILS_LOADED
  class AdminGroupScheduleChoicesTest < Bible270AdminRunsTestCase
    def test_first_run_offers_all_five_plans_and_selects_bible_270
      get admin_path

      assert_response :success
      assert_select "form[action='#{restart_path}'] label[for='b270-restart-plan'] select#b270-restart-plan[name='plan_choice'][required]" do
        assert_select 'option', count: 5
        assert_select 'option[value="270"][selected]', text: 'Bible 270 (270 days)'
        assert_select 'option[value="365"]', text: 'Plus95 (365 days)'
        assert_select 'option[value="mcheyne"]', text: 'M’Cheyne (365 days)'
        assert_select 'option[value="chronological"]', text: 'Chronological Bible in a Year (365 days)'
        assert_select 'option[value="thematic"]', text: '7 day Thematic (365 days)'
      end
    end

    def test_admin_and_profile_show_the_same_plan_descriptions
      get admin_path
      assert_select '#b270-restart-plan[aria-describedby="b270-admin-restart-descriptions"]'
      admin_terms = css_select('#b270-admin-restart-descriptions dt').map(&:text)
      admin_descriptions = css_select('#b270-admin-restart-descriptions dd').map(&:text)
      assert_equal ['Bible 270:', 'Plus95:', 'M’Cheyne:', 'Chronological:', '7 day Thematic:'], admin_terms
      assert_equal 5, admin_descriptions.size
      get "#{mount}/profile"
      assert_equal admin_terms, css_select('#b270-restart-descriptions dt').map(&:text)
      assert_equal admin_descriptions, css_select('#b270-restart-descriptions dd').map(&:text)
      assert_includes admin_descriptions, 'Read the whole Bible in 1 year, rotating through seven themes, one each day.'
    end

    def test_fixed_runs_display_their_schedule_without_a_plus95_toggle
      Bible270::Setting.close_enrollment!
      [Bible270::Mcheyne, Bible270::Chronological, Bible270::Thematic].each do |schedule|
        post restart_path, params: restart_params.merge(plan_choice: schedule::KEY, plus95_enabled: '1')

        assert_redirected_to admin_path
        run = Bible270::PlanRun.current
        assert_equal schedule::KEY, run.schedule_key
        refute run.plus95_enabled?
        refute Bible270::Setting.enrollment_closed?
        assert_equal run.id, @admin.reload.participation.plan_run_id
        assert @reader.reload.alumni?
        follow_redirect!

        assert_response :success
        assert_select 'h3', text: "Plan length: #{schedule::DAYS} days (#{schedule::NAME})"
        assert_select "form[action='#{plus95_path}']", count: 0
        assert_select 'select[name="plan_choice"] option[value="365"]'
        assert_select "select[name='plan_choice'] option[value='#{schedule::KEY}'][selected]"

        before = restart_snapshot
        patch plus95_path, params: { expected_run_id: run.id, plus95_enabled: '1' }
        assert_redirected_to admin_path
        assert_includes flash[:alert], '+95 cannot be changed on a fixed reading plan.'
        assert_equal before, restart_snapshot

        post "#{admin_path}/revert", params: { expected_run_id: run.id, confirm_revert: '1' }
        assert_redirected_to admin_path
        assert_equal @run.id, Bible270::PlanRun.current.id
        assert Bible270::Setting.enrollment_closed?
        refute @reader.reload.alumni?
      end
    end

    def test_new_members_follow_the_group_schedule_and_revert_restores_fixed_schedule_history
      @reader.mark_day_complete!(1)
      original = @reader.participation
      post restart_path, params: restart_params.merge(plan_choice: 'chronological')
      chronological = Bible270::PlanRun.current
      [@admin, @site_admin].each do |admin|
        admin.reload
        assert_equal Bible270::Chronological, admin.schedule
        assert_nil admin.participation.started_on
        assert_empty admin.checkoffs
      end
      assert @reader.reload.alumni?
      assert_equal [1], original.checkoffs.distinct.pluck(:day)

      change_status(@reader, 'active')
      reopened = @reader.reload.participation
      assert_equal chronological.id, reopened.plan_run_id
      assert_equal Bible270::Chronological, reopened.schedule
      assert_empty reopened.checkoffs
      newcomer = create_reader('New reader')
      assert_equal Bible270::Chronological, newcomer.schedule
      assert newcomer.mark_day_complete!(1)
      assert_equal [[1, 'reading', 0]], newcomer.checkoffs.pluck(:day, :track, :part)

      post restart_path, params: restart_params.merge(expected_run_id: chronological.id, plan_choice: 'mcheyne')
      latest = Bible270::PlanRun.current
      assert_equal Bible270::Mcheyne, @admin.reload.schedule
      assert_empty @admin.checkoffs
      assert newcomer.reload.alumni?

      post "#{admin_path}/revert", params: { expected_run_id: latest.id, confirm_revert: '1' }
      assert_equal chronological, Bible270::PlanRun.current
      assert_equal Bible270::Chronological, @admin.reload.schedule
      assert_equal reopened.id, @reader.reload.participation.id
      refute newcomer.reload.alumni?
      assert newcomer.day_complete?(1)
    end

    def test_run_default_switches_back_to_the_group_schedule_and_keeps_bible270_distinct
      post restart_path, params: restart_params.merge(plan_choice: 'mcheyne')
      change_status(@reader, 'active')
      membership = @reader.reload.participation
      plus95_path_for_reader = "#{reader_path(@reader)}/plus95"
      patch plus95_path_for_reader, params: { participation_id: membership.id, plus95_override: '0', confirm_restart: '1' }
      bible270 = @reader.reload.participation
      assert_equal Bible270::Plan, bible270.schedule
      assert_equal 270, bible270.plan_days
      get reader_path(@reader)
      assert_select 'select[name="plus95_override"] option[value="default"]', text: 'Run default (M’Cheyne)'

      choice = { participation_id: bible270.id, plus95_override: 'default' }
      assert_no_difference('Bible270::Participation.count') { patch plus95_path_for_reader, params: choice }
      assert_redirected_to "#{reader_path(@reader)}#b270-reader-plus95"
      assert_difference('Bible270::Participation.count', 1) do
        patch plus95_path_for_reader, params: choice.merge(confirm_restart: '1')
      end
      assert_equal Bible270::Mcheyne, @reader.reload.schedule
      assert_equal 1, @reader.today_day
      assert bible270.reload.alumni?
    end

    def test_explicit_bible_270_and_plus95_choices_set_the_run_default
      current_run_id = @run.id
      %w[365 270].each do |choice|
        post restart_path, params: restart_params.merge(expected_run_id: current_run_id, plan_choice: choice)

        assert_redirected_to admin_path
        run = Bible270::PlanRun.current
        refute_equal current_run_id, run.id
        assert_equal Bible270::Schedules::DEFAULT_KEY, run.schedule_key
        assert_equal choice.to_i, run.plan_days
        current_run_id = run.id
      end
    end

    def test_invalid_choices_do_not_fall_back_to_legacy_plus95
      before = restart_snapshot
      ['', 'bible270', 'unsupported', ['365'], { name: 'mcheyne' }].each do |choice|
        post restart_path, params: restart_params.merge(plan_choice: choice, plus95_enabled: '1')

        assert_redirected_to admin_path
        assert_includes flash[:alert], 'Choose a supported reading plan.'
        assert_equal before, restart_snapshot
      end

      post restart_path, params: restart_params.merge(plus95_enabled: 'true')
      assert_redirected_to admin_path
      assert_includes flash[:alert], 'Choose whether to include +95.'
      assert_equal before, restart_snapshot
    end

    def test_fixed_choice_still_requires_confirmation_and_the_current_run_id
      before = restart_snapshot
      params = restart_params.merge(plan_choice: 'mcheyne')
      post restart_path, params: params.except(:confirm_restart)
      assert_redirected_to admin_path
      assert_includes flash[:alert], 'Confirm starting a new run'
      assert_equal before, restart_snapshot

      post restart_path, params: params.merge(expected_run_id: @run.id + 1)
      assert_redirected_to admin_path
      assert_includes flash[:alert], 'The current run changed'
      assert_equal before, restart_snapshot
    end

    def test_either_missing_schedule_column_hides_fixed_choices_and_rejects_a_direct_request
      [Bible270::PlanRun, Bible270::Participation].each do |model|
        without_column(model, 'schedule_key') do
          before = restart_snapshot
          get admin_path

          assert_response :success
          assert_select 'select[name="plan_choice"] option', count: 2
          assert_select '#b270-admin-restart-descriptions dt + dd', count: 2
          assert_select 'select[name="plan_choice"] option[value="270"][selected]'
          assert_select 'select[name="plan_choice"] option[value="365"]'

          post restart_path, params: restart_params.merge(plan_choice: 'chronological')
          assert_redirected_to admin_path
          assert_includes flash[:alert], 'pending database migrations'
          assert_equal before, restart_snapshot
        end
      end
    end

    def test_missing_plus95_column_rejects_the_explicit_plus95_choice
      without_column(Bible270::PlanRun, 'plus95_enabled') do
        before = restart_snapshot
        post restart_path, params: restart_params.merge(plan_choice: '365')

        assert_redirected_to admin_path
        assert_includes flash[:alert], '+95 database migration'
        assert_equal before, restart_snapshot
      end
    end

  private

    def plus95_path = "#{admin_path}/run-plus95"

    def restart_snapshot
      [membership_snapshot, Bible270::Setting.order(:id).map(&:attributes)]
    end

    def without_column(model, column)
      original_columns = model.ignored_columns
      model.ignored_columns = original_columns + [column]
      model.reset_column_information
      yield
    ensure
      model.ignored_columns = original_columns
      model.reset_column_information
    end
  end
end
