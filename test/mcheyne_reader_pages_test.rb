# frozen_string_literal: true

require 'test_helper'

if RAILS_LOADED
  class McheyneReaderPagesTest < ActionDispatch::IntegrationTest
    TURBO = { 'Accept' => 'text/vnd.turbo-stream.html' }.freeze

    def setup
      needs_rails!
      clear_engine_tables!
      @reader = create_reader('pat')
      @reader.restart_personal_plan!('mcheyne', expected_participation_id: @reader.participation.id)
      @reader.reload.reload_progress
      @plus95 = create_reader('eli')
      @plus95.participation.update!(plus95_override: true)
    end

    def test_overview_and_daily_checkoffs_follow_the_personal_schedule
      seed_completed_days(@plus95, [1])
      sign_in_as(@reader)
      get "#{mount}/"
      assert_response :success
      assert_select 'h1', text: %r{M’Cheyne}
      assert_select '.b270-grid a.b270-cell', count: 365
      assert_select ".b270-grid a[href='#{day_path(1)}'][title='Genesis 1; Matthew 1 · Ezra 1; Acts 1']"

      get day_path(1)
      assert_response :success
      assert_select '.b270-dayhead .k', text: 'M’Cheyne · Day 1'
      assert_equal %w[Morning Evening], css_select('#readings .b270-cat').map(&:text)
      assert_equal ['Genesis 1', 'Matthew 1', 'Ezra 1', 'Acts 1'], css_select('#readings .b270-part a').map(&:text)
      assert_select '#readings form[data-b270-checkoff]', count: 4

      toggle_part('family', 0)
      assert_select 'turbo-stream[target="reading_1_family"] .b270-part.done', count: 1
      get "#{mount}/progress"
      assert_select '.b270-progress-heading h1', text: 'Your M’Cheyne reading journey'
      assert_select '.b270-next-steps a', text: 'Matthew 1'
      assert_select ".b270-next-steps a[href='#{day_path(1)}#reading_1_secret']", text: 'Ezra 1'
      assert_equal %w[Morning Evening], css_select('.b270-tracks .lab').map(&:text)

      toggle_part('family', 1)
      toggle_part('secret', 0)
      toggle_part('secret', 1)
      assert_select 'turbo-stream[target="day_progress_1"] strong', text: 'Day 1 complete'
      assert_select 'turbo-stream[target="day_progress_1"] .b270-day-complete span', text: 'All 4 portions are checked off.'
      assert_select 'turbo-stream[target="completers_1"] a', count: 1 do |links|
        assert_equal @reader.display_name, links.first['title']
      end

      get day_path(365)
      assert_equal ['2 Chronicles 36', 'Revelation 22', 'Malachi 4', 'John 21'], css_select('#readings .b270-part a').map(&:text)
      assert_select '.b270-daynav button[aria-label="Next day unavailable"]'
    end

    def test_checkoffs_from_the_wrong_schedule_are_rejected_and_not_counted
      membership = @reader.participation
      rows = @plus95.schedule.present_tracks(1).map do |track|
        { reader_id: @reader.id, day: 1, track: track, part: 0 }
      end
      assert_raises(ArgumentError) { Bible270::Checkoff.insert_all(rows) }
      assert_empty membership.checkoffs
      Bible270::Checkoff.insert_all(rows.map { |row| row.merge(participation_id: membership.id) })
      assert_equal :none, @reader.reload_progress.day_status(1)
      assert_equal 0, Bible270::Reader.completed_days_by_id[@reader.id]
      assert_empty Bible270::Reader.completers_for(1, schedule: Bible270::Mcheyne)
    end

    def test_daily_passages_can_label_different_original_languages_on_one_track
      @reader.update_bible_version('HEB/GRK')
      sign_in_as(@reader)
      get day_path(1)
      assert_response :success
      assert_equal ['(Hebrew)', '(Greek)'], css_select('#reading_1_family .b270-version').map(&:text)
      assert_equal ['(Hebrew)', '(Greek)'], css_select('#reading_1_secret .b270-version').map(&:text)
    end

    def test_public_progress_uses_the_subjects_schedule_and_only_its_reflection_dots
      thread = @reader.comments.create!(day: 1, body: 'Family reflection')
      @plus95.comments.create!(day: 2, body: 'Bible 270 reflection')
      hidden = @reader.comments.create!(day: 3, body: 'Hidden thread')
      @plus95.comments.create!(day: 3, parent: hidden, body: 'Reply to hidden thread')
      hidden.hide!
      seed_completed_days(@reader, [1])
      sign_in_as(@plus95)

      get "#{mount}/"
      assert_select ".b270-grid a.talk[href='#{day_path(1)}']", count: 0
      assert_select ".b270-grid a.talk[href='#{day_path(2)}']"

      get "#{mount}/readers/#{@reader.id}"
      assert_response :success
      assert_select '.b270-grid a.b270-cell', count: 0
      assert_select '.b270-grid span.b270-cell', count: 365
      assert_select '.b270-grid span.b270-cell.complete.talk', text: '1'
      assert_select '.b270-grid .talk', count: 1
      assert_equal %w[Morning Evening], css_select('.b270-tracks .lab').map(&:text)
      assert_select "#comment-#{thread.id} .b270-cmeta a[href='#{day_path(1)}?reflection_plan=mcheyne']", text: 'Day 1'

      get day_path(1), params: { reflection_plan: 'mcheyne' }
      assert_select 'h1', text: 'M’Cheyne · Day 1 reflections'
      assert_select '#readings, .b270-toggle', count: 0
    end

    def test_print_has_one_full_calendar_with_morning_and_evening_columns
      @reader.checkoffs.create!(day: 1, track: 'secret', part: 1)
      sign_in_as(@reader)
      get "#{mount}/progress/print"
      assert_response :success
      assert_select 'h1#checklist-title', text: 'M’Cheyne reading checklist'
      assert_select 'main.checklist-mcheyne table.screen-checklist', count: 1
      assert_select '#extension-title', count: 0
      assert_select '.checklist-heading .print-only', text: %r{Two morning readings, then two evening readings}
      assert_select 'tbody tr, .compact-day', count: 730
      assert_equal %w[Morning Evening], css_select('thead th[class^="track-"]').map(&:text)
      assert_equal ['Genesis 1', 'Matthew 1', 'Ezra 1', 'Acts 1'], css_select('#day-1 .reference').map(&:text)
      assert_equal ['', '', '', '✓'], css_select('#day-1 .box').map(&:text)
      assert_select '#day-365 .track-secret .reference', text: 'John 21'
      assert_select '.compact-day:first-child [aria-label="Acts 1 — Read"] .box', text: '✓'
    end

    def test_community_reserves_the_270_day_milestone_for_plus95
      seed_completed_days(@reader, 1..270)
      seed_completed_days(@plus95, 1..270)
      sign_in_as(@reader)
      get "#{mount}/community"
      assert_response :success
      assert_equal ['Bible 270 +95', 'M’Cheyne'], css_select('.b270-community-plan').map(&:text)
      assert_select '.b270-bar[aria-valuenow="270"][aria-valuemax="365"]', count: 2
      assert_select '.b270-community-completion', count: 1, text: %r{\ACompleted 270 days · }

      seed_completed_days(@reader, 271..365)
      get "#{mount}/community"
      assert_select '.b270-community-completion', count: 1, text: %r{\ACompleted 365 days of M’Cheyne · }
      assert_select '.b270-community-completion', count: 1, text: %r{\ACompleted 270 days · }
    end

  private

    def mount = Bible270.config.mount_at.chomp('/')

    def day_path(day) = "#{mount}/day/#{day}"

    def create_reader(name)
      email = "#{name}@example.org"
      Bible270::Reader.create!(provider: 'email', uid: email, email: email, display_name: name.capitalize)
    end

    def sign_in_as(reader)
      _record, raw = Bible270::SignInToken.issue!(reader.email)
      get "#{mount}/sign_in/email/#{raw}"
    end

    def toggle_part(track, part)
      post "#{day_path(1)}/toggle/#{track}/#{part}", params: { checked: '1', participation_id: @reader.participation.id }, headers: TURBO
      assert_response :success
    end

    def seed_completed_days(reader, days)
      membership = reader.participation
      now = Time.current
      rows = days.flat_map do |day|
        reader.schedule.present_tracks(day).flat_map do |track|
          reader.schedule.parts_for(day, track).each_index.map do |part|
            { reader_id: reader.id, participation_id: membership.id, day: day, track: track, part: part,
              created_at: now, updated_at: now }
          end
        end
      end
      Bible270::Checkoff.insert_all(rows)
    end
  end
end
