# frozen_string_literal: true

require 'test_helper'

if RAILS_LOADED
  class ThematicReaderPagesTest < ActionDispatch::IntegrationTest
    def setup
      needs_rails!
      clear_engine_tables!
      @reader = Bible270::Reader.create!(provider: 'email', uid: 'thematic@example.org', email: 'thematic@example.org', display_name: 'Thematic Reader')
    end

    def test_personal_restart_shows_the_daily_theme_and_preserves_prior_progress
      previous = @reader.participation
      @reader.mark_day_complete!(1)
      sign_in
      get "#{mount}/profile"
      assert_select '#b270-profile-plus95 option[value="thematic"]', text: '7 day Thematic (365 days)'
      assert_select '#b270-profile-restart option[value="thematic"]', text: '7 day Thematic (365 days)'

      post "#{mount}/profile/restart", params: { plan_length: 'thematic', expected_participation_id: previous.id, confirm_restart: '1' }
      assert_response :see_other
      assert_equal Bible270::Thematic, @reader.reload.schedule
      assert_equal 1, @reader.today_day
      assert_empty @reader.checkoffs
      assert previous.reload.alumni?
      assert_equal [1], previous.checkoffs.distinct.pluck(:day)

      get "#{mount}/day/1"
      assert_select '.b270-dayhead .k', text: '7 day Thematic · Day 1'
      assert_select '.b270-cat', text: 'Poetical & Wisdom Books'
      assert_select '.b270-ref a', text: 'Psalm 1-7'
      assert_select 'form[data-b270-checkoff]', count: 1

      post "#{mount}/day/1/toggle/reading/0", params: { checked: '1', participation_id: @reader.participation.id }
      assert @reader.reload.reload_progress.day_complete?(1)
      get "#{mount}/day/146"
      assert_select '.b270-cat', text: 'Letters, Epistles & Revelation'
      assert_select '.b270-ref a', text: 'Ephesians 4-6'
      get "#{mount}/progress/print"
      assert_select '#checklist-title', text: '7 day Thematic reading checklist'
      assert_select '#day-365 .reference', text: 'Song of Solomon 6-8'
    end

  private

    def mount = Bible270.config.mount_at.chomp('/')

    def sign_in
      _record, token = Bible270::SignInToken.issue!(@reader.email)
      get "#{mount}/sign_in/email/#{token}"
    end
  end
end
