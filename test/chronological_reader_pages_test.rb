# frozen_string_literal: true

require 'test_helper'

if RAILS_LOADED
  class ChronologicalReaderPagesTest < ActionDispatch::IntegrationTest
    NAME = 'Chronological Bible in a Year'
    CHOICE = "#{NAME} (365 days)".freeze
    TURBO = { 'Accept' => 'text/vnd.turbo-stream.html' }.freeze

    def setup
      needs_rails!
      clear_engine_tables!
      @reader = create_reader('Pat')
    end

    def test_profile_plan_length_selector_confirms_the_switch_and_shows_the_chronological_overview
      sign_in_as(@reader)
      profile = "#{mount}/profile"
      get profile
      assert_response :success
      assert_select '#b270-profile-plus95 option[value="chronological"]', text: CHOICE

      choice = { participation_id: @reader.participation.id, plus95_override: 'chronological' }
      assert_no_difference('Bible270::Participation.count') { patch "#{profile}/plus95", params: choice }
      assert_redirected_to "#{profile}#b270-profile-plus95"
      follow_redirect!
      assert_select '#b270-profile-plus95 form' do
        assert_select 'strong', text: CHOICE
        assert_select 'input[name="plus95_override"][value="chronological"]'
        assert_select 'input[name="confirm_restart"][value="1"]'
      end

      patch "#{profile}/plus95", params: choice.merge(confirm_restart: '1')
      follow_redirect!
      assert_response :success
      assert_select '#b270-profile-plus95 h2', text: "Plan length: 365 days (#{NAME})"
      assert_select '#b270-profile-plus95 option[value="chronological"][selected]'

      get "#{mount}/"
      assert_response :success
      assert_select 'h1', text: %r{#{NAME}}
      assert_select '.b270-eyebrow', text: '365-day reading plan'
      assert_select '.lede', text: %r{Read the whole Bible in historical order in 1 year\.}
      assert_select '.b270-grid a.b270-cell', count: 365
      assert_select ".b270-grid a.now[href='#{day_path(1)}'][title='Genesis 1-3']"
    end

    def test_profile_restart_offers_chronological_and_admin_history_keeps_its_name_and_progress
      sign_in_as(@reader)
      profile = "#{mount}/profile"
      get profile
      assert_response :success
      assert_select '#b270-profile-restart option[value="chronological"]', text: 'Chronological (365 days)'
      assert_select '#b270-restart-descriptions dt', text: 'Chronological:'
      assert_select '#b270-restart-descriptions dd', text: 'Read the whole Bible in historical order in 1 year.'

      post "#{profile}/restart", params: restart_params('chronological')
      assert_response :see_other
      @reader.reload.reload_progress.mark_day_complete!(1)

      admin = create_reader('Admin', admin: true)
      sign_in_as(admin)
      admin_reader = "#{mount}/admin/readers/#{@reader.id}"
      get admin_reader
      assert_response :success
      assert_select '#b270-reader-plus95 h2', text: "Plan length: 365 days (#{NAME})"
      assert_select '#b270-reader-plus95 option[value="chronological"][selected]', text: CHOICE
      assert_select '.b270-grid .b270-cell', count: 365
      assert_select '#day-365 button[title="Revelation 19-22"]'

      choice = { participation_id: @reader.participation.id, plus95_override: 'default' }
      patch "#{admin_reader}/plus95", params: choice
      assert_redirected_to "#{admin_reader}#b270-reader-plus95"
      follow_redirect!
      assert_select '#b270-reader-plus95 input[name="confirm_restart"][value="1"]'
      patch "#{admin_reader}/plus95", params: choice.merge(confirm_restart: '1')
      follow_redirect!
      assert_response :success
      assert_select '#b270-run-history tbody tr', text: %r{#{NAME}} do
        assert_select 'td', text: '1/365'
      end
    end

    def test_day_checkoffs_and_progress_use_one_box_per_listed_range
      start_chronological
      @reader.update_bible_version('HEB/GRK')
      sign_in_as(@reader)
      get day_path(60)
      assert_response :success
      assert_select '.b270-dayhead .k', text: "#{NAME} · Day 60"
      assert_select '#readings .b270-cat', count: 1, text: 'Reading'
      assert_equal ['Numbers 14-15', 'Psalm 90'], css_select('#readings .b270-ref a').map(&:text)
      assert_equal ['(Hebrew)', '(Hebrew)'], css_select('#readings .b270-version').map(&:text)
      assert_select '#readings form[data-b270-checkoff]', count: 2

      toggle_part(60, 0)
      assert_select 'turbo-stream[target="reading_60_reading"] .b270-parts-meta', text: %r{1 of 2 passages}
      assert_select 'turbo-stream[target="day_progress_60"] .b270-day-complete', count: 0

      get "#{mount}/progress"
      assert_response :success
      assert_select '.b270-progress-heading h1', text: "Your #{NAME} reading journey"
      assert_equal ['Reading'], css_select('.b270-tracks .lab').map(&:text)
      assert_select ".b270-next-steps a[href='#{day_path(60)}#reading_60_reading']", text: 'Psalm 90'

      toggle_part(60, 1)
      assert_select 'turbo-stream[target="day_progress_60"] strong', text: 'Day 60 complete'
      assert_select 'turbo-stream[target="completers_60"] a', count: 1
      get "#{mount}/progress"
      assert_select '.b270-tracks .val', text: '1/365'
    end

    def test_single_range_has_one_checkoff_and_the_language_of_the_passage
      start_chronological
      @reader.update_bible_version('HEB/GRK')
      sign_in_as(@reader)
      get day_path(365)
      assert_response :success
      assert_select '.b270-dayhead .k', text: "#{NAME} · Day 365"
      assert_select '.b270-daynav button[aria-label="Next day unavailable"]'
      assert_select '#readings form[data-b270-checkoff]', count: 1
      assert_select '#reading_365_reading .b270-ref a', text: 'Revelation 19-22'
      assert_select '#reading_365_reading .b270-version', text: '(Greek)'
      toggle_part(365, 0)
      assert_select 'turbo-stream[target="day_progress_365"] strong', text: 'Day 365 complete'
      assert_select 'turbo-stream[target="day_progress_365"] .b270-day-complete span', text: 'The reading is checked off.'
    end

    def test_switching_between_two_365_day_schedules_does_not_reuse_progress
      previous = @reader.restart_personal_plan!('mcheyne', expected_participation_id: @reader.participation.id)
      @reader.mark_day_complete!(1)
      sign_in_as(@reader)
      profile = "#{mount}/profile"
      choice = { participation_id: previous.id, plus95_override: 'chronological' }
      patch "#{profile}/plus95", params: choice
      assert_redirected_to "#{profile}#b270-profile-plus95"
      assert previous.reload.active?

      patch "#{profile}/plus95", params: choice.merge(confirm_restart: '1')
      assert_redirected_to profile
      assert_equal Bible270::Chronological, @reader.reload.schedule
      assert_equal 1, @reader.today_day
      assert_empty @reader.checkoffs
      assert_equal 365, previous.reload.plan_days
      assert_equal 4, previous.checkoffs.count
      assert previous.alumni?
    end

    def test_invalid_part_indexes_do_not_complete_chronological_readings
      start_chronological
      checkoff = { reader_id: @reader.id, day: 1, track: 'reading', part: 1 }
      assert_raises(ArgumentError) { Bible270::Checkoff.insert_all([checkoff]) }
      # Even if a bulk import bypasses validation, the extra part is not the reading for that day.
      Bible270::Checkoff.insert_all([checkoff.merge(participation_id: @reader.participation.id)])
      assert_equal :none, @reader.day_status(1)
      assert_empty @reader.read_parts_for(1, 'reading')
      assert_empty Bible270::Reader.completers_for(1, schedule: Bible270::Chronological)
      assert_equal 0, Bible270::Reader.completed_days_by_id[@reader.id]
    end

    def test_print_checklist_has_one_reading_column_and_no_plus95_section
      start_chronological
      @reader.checkoffs.create!(day: 60, track: 'reading', part: 1)
      sign_in_as(@reader)
      get "#{mount}/progress/print"
      assert_response :success
      assert_select 'h1#checklist-title', text: "#{NAME} reading checklist"
      assert_select 'main.checklist-chronological table.screen-checklist', count: 1
      assert_select '#extension-title', count: 0
      assert_select 'tbody tr', count: 365
      assert_select '.compact-day', count: 365
      assert_equal ['Reading'], css_select('thead th[class^="track-"]').map(&:text)
      assert_equal ['Numbers 14-15', 'Psalm 90'], css_select('#day-60 .reference').map(&:text)
      assert_equal ['', '✓'], css_select('#day-60 .box').map(&:text)
      assert_select '.compact-day:nth-child(60) [aria-label="Psalm 90 — Read"] .box', text: '✓'
      assert_select '#day-365 .reference', text: 'Revelation 19-22'
    end

    def test_community_and_public_progress_name_the_plan_without_a_270_day_milestone
      start_chronological
      seed_completed_days(1..270)
      sign_in_as(create_reader('Sam'))
      get "#{mount}/community"
      assert_response :success
      assert_select '.b270-community-plan', text: NAME
      assert_select '.b270-bar[aria-valuenow="270"][aria-valuemax="365"]' do |bars|
        assert_match(%r{270 of 365 days complete in #{NAME}}, bars.first['aria-valuetext'])
      end
      assert_select '.b270-community-completion', count: 0

      seed_completed_days(271..365)
      get "#{mount}/community"
      assert_select '.b270-community-completion', text: %r{Completed 365 days of #{NAME}}
      get "#{mount}/readers/#{@reader.id}"
      assert_response :success
      assert_select 'p', text: %r{#{NAME} · 365 of 365 days complete}
      assert_select '.b270-grid span.b270-cell.complete', count: 365
      assert_select '.b270-grid a.b270-cell', count: 0
    end

  private

    def mount = Bible270.config.mount_at.chomp('/')

    def day_path(day) = "#{mount}/day/#{day}"

    def create_reader(name, **attributes)
      email = "#{name.downcase}@example.org"
      Bible270::Reader.create!(provider: 'email', uid: email, email: email, display_name: name, **attributes)
    end

    def sign_in_as(reader)
      _record, raw = Bible270::SignInToken.issue!(reader.email)
      get "#{mount}/sign_in/email/#{raw}"
    end

    def restart_params(key)
      { plan_length: key, expected_participation_id: @reader.participation.id, confirm_restart: '1' }
    end

    def start_chronological
      @reader.restart_personal_plan!('chronological', expected_participation_id: @reader.participation.id)
      @reader.reload.reload_progress
    end

    def toggle_part(day, part)
      post "#{day_path(day)}/toggle/reading/#{part}", params: { checked: '1', participation_id: @reader.participation.id }, headers: TURBO
      assert_response :success
    end

    def seed_completed_days(days)
      membership = @reader.participation
      rows = days.flat_map do |day|
        @reader.schedule.parts_for(day, 'reading').each_index.map do |part|
          { reader_id: @reader.id, participation_id: membership.id, day: day, track: 'reading', part: part }
        end
      end
      Bible270::Checkoff.insert_all(rows)
    end
  end
end
