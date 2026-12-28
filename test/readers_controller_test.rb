# frozen_string_literal: true

require 'test_helper'

if RAILS_LOADED
  class ReadersControllerTest < ActionDispatch::IntegrationTest
    def setup
      needs_rails!
      clear_engine_tables!
      @previous_admins = Bible270.config.admin_emails
      @reader = Bible270::Reader.create!(provider: 'email', uid: 'r@example.org',
                                         email: 'r@example.org', display_name: 'R Reader')
      @other = Bible270::Reader.create!(provider: 'email', uid: 'o@example.org',
                                        email: 'o@example.org', display_name: 'Other Reader')
    end

    def teardown
      Bible270.config.admin_emails = @previous_admins
    end

    def mount = Bible270.config.mount_at.chomp('/')

    def sign_in_as(reader)
      _record, raw = Bible270::SignInToken.issue!(reader.email)
      get "#{mount}/sign_in/email/#{raw}"
    end

    def test_mention_suggestions_require_a_signed_in_reader
      get "#{mount}/mention-suggestions", params: { q: 'oth' }, as: :json

      assert_response :unauthorized
      assert_empty response.body
    end

    def test_mention_suggestions_return_only_public_name_and_canonical_handle
      @other.update!(first_name: 'Other', last_name: 'Reader')
      sign_in_as(@reader)

      get "#{mount}/mention-suggestions", params: { q: 'oth' }, as: :json

      assert_response :success
      assert_match(%r{private}, response.headers['Cache-Control'])
      assert_match(%r{no-store}, response.headers['Cache-Control'])
      suggestions = response.parsed_body.fetch('suggestions')
      assert_equal [{ 'name' => 'Other Reader', 'handle' => '@other.reader' }], suggestions
      assert_equal %w[handle name], suggestions.first.keys.sort
    end

    def test_the_community_page_lists_readers
      get "#{mount}/community"

      assert_response :success
      assert_select 'p.b270-eyebrow', text: 'Community'
      assert_select 'h1', text: 'Reading together'
      assert_match(%r{R Reader}, response.body)
      assert_match(%r{Other Reader}, response.body)
      assert_select "a[aria-label='R Reader'][href='#{mount}/readers/#{@reader.id}'] .b270-avatar", count: 1
      assert_select '.b270-li .sub', text: %r{\Ajoined [A-Z][a-z]{2} \d{1,2} \d{4}\z}, count: 2
    end

    def test_the_community_is_alphabetical_instead_of_ranked_by_progress
      @reader.mark_through!(5)
      get "#{mount}/community"

      assert_response :success
      assert_operator response.body.index('Other Reader'), :<, response.body.index('R Reader'),
                      'progress should not determine community standing'
      refute_match(%r{days? read}, response.body)
    end

    def test_community_does_not_calculate_or_show_progress_for_a_visitor
      calculated = false
      calculation = -> do
        calculated = true
        {}
      end
      Bible270::Reader.stub(:completed_days_by_id, calculation) do
        get "#{mount}/community"
      end

      refute calculated
      assert_select 'p.lede', text: 'Walking through the Word, sharing reflections and encouraging one another.'
      assert_select '.b270-community-heading .b270-todaylink', count: 0
      assert_select '.b270-reader-progress, .b270-admin-progress, .b270-community-status', count: 0
      assert_select "a[href^='#{mount}/admin/readers/']", count: 0
    end

    def test_community_shows_progress_and_links_an_ordinary_reader_to_today
      Bible270::Setting.set_run_start_date!(Bible270.today - 4)
      sign_in_as(@reader)

      get "#{mount}/community"

      assert_response :success
      assert_select '.b270-community-reader-details .b270-reader-progress span.b270-reader-progress-count',
                    text: '0 / 270 days', count: 2
      assert_select '.b270-community-heading > h1 + a.b270-todaylink[href=?]', "#{mount}/day/5", text: 'Go to today (Day 5)'
      assert_select 'p.lede', text: 'Walking through the Word, sharing reflections and encouraging one another.'
      assert_select '.b270-admin-progress', count: 0
    end

    def test_community_shows_admins_a_linked_completed_day_count
      @reader.mark_through!(2)
      Bible270.config.admin_emails = [@other.email]
      sign_in_as(@other)

      get "#{mount}/community"

      assert_select "a.b270-admin-progress[href='#{mount}/admin/readers/#{@reader.id}']",
                    text: '2 / 270 days'
    end

    def test_admin_community_counts_only_fully_completed_days
      @reader.checkoffs.create!(day: 1, track: 'ot', part: 0)
      Bible270.config.admin_emails = [@other.email]
      sign_in_as(@other)

      get "#{mount}/community"

      assert_select "a.b270-admin-progress[href='#{mount}/admin/readers/#{@reader.id}']",
                    text: '0 / 270 days'
    end

    def test_the_overview_links_to_fellow_readers_without_previewing_them
      get "#{mount}/"

      assert_response :success
      assert_select 'h2.b270-section-h', text: 'Reading together', count: 0
      assert_select "a[href='#{mount}/community']", text: 'Meet your fellow readers →'
      refute_match(%r{R Reader|Other Reader}, response.body)
    end

    def test_the_overview_shows_the_signed_in_readers_effective_start_date
      start_date = Bible270.today - 5
      @reader.set_start_date!(start_date)
      sign_in_as(@reader)

      get "#{mount}/"

      assert_select '.b270-bignum .of', text: %r{of 270 days complete.*plan started on #{Regexp.escape(start_date.strftime('%b %-d, %Y'))}}
    end

    def test_my_progress_does_not_repeat_the_start_date
      @reader.set_start_date!(Bible270.today - 5)
      sign_in_as(@reader)

      get "#{mount}/progress"

      refute_match(%r{plan started on}, response.body)
    end

    def test_reader_pages_omit_start_date_status_and_controls
      @reader.set_start_date!(Bible270.today - 9)
      sign_in_as(@reader)

      ["#{mount}/", "#{mount}/progress"].each do |path|
        get path

        assert_response :success
        refute_match(%r{reading at your own pace|Change start date|Set a start date}, response.body)
      end
    end

    # ---- the progress page -------------------------------------------------

    def test_the_progress_page_invites_a_visitor_to_sign_in
      get "#{mount}/progress"

      assert_response :success
      assert_match(%r{Sign in}i, response.body)
      refute_match(%r{days complete}, response.body)
      assert_select '.b270-next-steps', count: 0
      assert_select 'h2', text: 'Your recent reflections', count: 0
      refute_match(%r{You have not written any reflections yet}, response.body)
    end

    def test_the_progress_page_shows_a_readers_standing
      @reader.mark_through!(4)
      sign_in_as(@reader)

      get "#{mount}/progress"

      assert_response :success
      assert_select 'p.b270-eyebrow', text: 'My Progress'
      assert_select 'h1', text: 'Your reading journey'
      assert_match(%r{4}, response.body)
      assert_match(%r{days complete}, response.body)
      assert_select '.b270-next-steps', count: 0
    end

    def test_the_progress_page_links_partially_read_days_to_remaining_portions
      @reader.checkoffs.create!(day: 1, track: 'ot', part: 0)
      @reader.reload_progress
      sign_in_as(@reader)

      get "#{mount}/progress"

      assert_select '.b270-next-steps' do
        assert_select 'h2.b270-subhead', text: 'Finish what you started'
        assert_select 'a[href$="/day/1#reading_1_ot"]', text: 'Genesis 2'
        assert_select 'a[href$="/day/1#reading_1_ot"]', text: 'Genesis 3'
        assert_select 'a[href$="/day/1#reading_1_nt"]', text: 'Matthew 1'
        assert_select 'a[href$="/day/1#reading_1_pp"]', text: 'Psalm 1'
        assert_select 'a.b270-task-link', text: %r{Continue}
      end
    end

    def test_additional_partially_read_days_point_to_the_collapsed_day_index
      6.times { |day| @reader.checkoffs.create!(day: day + 1, track: 'ot', part: 0) }
      @reader.reload_progress
      sign_in_as(@reader)

      get "#{mount}/progress"

      assert_select '.b270-next-note', text: 'View 1 more partially read day under “View all 270 days”.'
    end

    def test_overview_and_progress_place_today_beside_the_next_reading
      @reader.mark_through!(2)
      @reader.set_start_date!(Bible270.today - 1)
      sign_in_as(@reader)

      ["#{mount}/", "#{mount}/progress"].each do |path|
        get path

        assert_select '.b270-progress-actions' do
          assert_select '> a.b270-btn[href=?]', "#{mount}/day/3", text: 'Continue reading — Day 3 →'
          assert_select '> a.b270-btn + a.b270-todaylink[href=?]', "#{mount}/day/2", text: 'Go to today (Day 2)'
        end
      end
    end

    def test_a_reader_behind_schedule_gets_clear_recovery_choices
      @reader.set_start_date!(Bible270.today - 9)
      sign_in_as(@reader)

      get "#{mount}/progress"

      assert_select '.b270-progress-actions' do
        assert_select 'a.b270-btn[href$="/day/1"]', text: %r{Catch up from Day 1}
        assert_select 'a.b270-todaylink[href$="/day/10"]', text: %r{Read with the community}
      end
      refute_match(%r{Choose the reading|next unfinished reading|completed readings stay saved}, response.body)
    end

    def test_recovery_choices_are_hidden_when_the_next_reading_is_today
      @reader.set_start_date!(Bible270.today)
      sign_in_as(@reader)

      get "#{mount}/progress"

      assert_select 'a', text: %r{Catch up from}, count: 0
      assert_select 'a', text: %r{Read with the community}, count: 0
      assert_match(%r{Start reading — Day 1}, response.body)
    end

    def test_the_progress_page_lists_recent_reflections_with_day_edit_links
      comment = @reader.comments.create!(day: 2, body: 'A note to myself')
      sign_in_as(@reader)

      get "#{mount}/progress"

      assert_match(%r{A note to myself}, response.body)
      assert_select "a.b270-cedit[href='#{mount}/day/2?edit=#{comment.id}#comment-#{comment.id}']", text: 'edit'
    end

    def test_reader_and_progress_pages_show_likes_and_visible_replies_in_order
      reflection = @reader.comments.create!(day: 2, body: 'A shared thought')
      first = @other.comments.create!(day: 2, body: 'First answer', parent: reflection,
                                      created_at: 2.days.ago)
      second = @other.comments.create!(day: 2, body: 'Second answer', parent: reflection,
                                       created_at: 1.day.ago)
      hidden = @other.comments.create!(day: 2, body: 'Hidden answer', parent: reflection, approved: false)
      reflection.likes.create!(reader: @other)
      first.likes.create!(reader: @reader)
      sign_in_as(@reader)

      ["#{mount}/progress", "#{mount}/readers/#{@reader.id}"].each do |path|
        get path

        assert_response :success
        assert_select "#likes-#{reflection.id} .b270-likecount", text: '1'
        assert_select "#likers-#{reflection.id} .b270-liker-name", text: @other.display_name
        assert_select "#replies-#{reflection.id}" do
          assert_select '.b270-reply', count: 2
          assert_select "#comment-#{first.id} .b270-cmeta", text: %r{Other Reader}
          assert_select "#likes-#{first.id} .b270-likecount", text: '1'
          assert_select "#comment-#{hidden.id}", count: 0
        end
        replies = css_select("#replies-#{reflection.id} > .b270-reply").map { |node| node['id'] }
        assert_equal ["comment-#{first.id}", "comment-#{second.id}"], replies
        assert_select "form[action='#{mount}/comments/#{reflection.id}/like'][data-turbo-stream='true']"
        assert_select '#b270-interaction-status', count: 1
        assert_includes response.body, 'window.Bible270InteractionUI'
      end
    end

    def test_self_replies_appear_only_once_and_other_contributions_are_preserved
      reflection = @reader.comments.create!(day: 2, body: 'My thought')
      own_reply = @reader.comments.create!(day: 2, body: 'My follow-up', parent: reflection)
      other_reflection = @other.comments.create!(day: 3, body: 'Someone else starts')
      contribution = @reader.comments.create!(day: 3, body: 'My answer elsewhere', parent: other_reflection)
      sign_in_as(@reader)

      ["#{mount}/progress", "#{mount}/readers/#{@reader.id}"].each do |path|
        get path

        assert_select "#comment-#{own_reply.id}", count: 1
        assert_select "#replies-#{reflection.id} #comment-#{own_reply.id}", count: 1
        assert_select "#likes-#{own_reply.id}", count: 1
        assert_select "#comment-#{contribution.id}", count: 1
        assert_select "#likes-#{contribution.id}", count: 1
      end
    end

    def test_public_reader_likes_are_visible_but_not_mutable_to_visitors
      reflection = @reader.comments.create!(day: 2, body: 'A thought to appreciate')
      reflection.likes.create!(reader: @other)

      get "#{mount}/readers/#{@reader.id}"

      assert_select "#likes-#{reflection.id} .b270-likecount", text: '1'
      assert_select "#likes-#{reflection.id} form", count: 0
      assert_select '.b270-cedit', count: 0
    end

    def test_admins_can_edit_reader_reflections_and_replies_but_ordinary_readers_cannot
      reflection = @reader.comments.create!(day: 2, body: 'Admin may edit this')
      reply = @other.comments.create!(day: 2, body: 'Admin may edit this reply', parent: reflection)
      sign_in_as(@reader)

      get "#{mount}/readers/#{@reader.id}"
      assert_select '.b270-cedit', count: 0

      Bible270.config.admin_emails = [@other.email]
      sign_in_as(@other)
      get "#{mount}/readers/#{@reader.id}"

      [reflection, reply].each do |comment|
        assert_select "#comment-#{comment.id} > div > .b270-cmeta a.b270-cedit" \
                      "[href='#{mount}/day/2?edit=#{comment.id}#comment-#{comment.id}']", text: 'edit'
      end
      assert_select 'form[action*="/admin/comments/"]', count: 0
    end

    def test_reflection_likes_on_progress_can_be_updated_with_turbo
      reflection = @reader.comments.create!(day: 2, body: 'A thought')
      sign_in_as(@reader)
      get "#{mount}/progress"

      assert_select "#likes-#{reflection.id}"
      post "#{mount}/comments/#{reflection.id}/like", params: { liked: '1' },
                                                      headers: { 'Accept' => 'text/vnd.turbo-stream.html' }

      assert_response :success
      assert_select "turbo-stream[action='replace'][target='likes-#{reflection.id}']" do
        assert_select '.b270-likecount', text: '1'
      end
    end

    def test_the_progress_page_uses_the_standard_collapsed_day_index
      sign_in_as(@reader)
      get "#{mount}/progress"

      assert_select 'details.b270-index' do
        assert_select 'summary', text: 'View all 270 days'
        assert_select '.b270-grid', count: 1
      end
      assert_select 'details.b270-index[open]', count: 0
      refute_match(%r{Every day at a glance|How others are doing|Your profile}, response.body)
    end

    def test_a_reader_page_renders
      get "#{mount}/readers/#{@reader.id}"

      assert_response :success
      assert_match(%r{R Reader}, response.body)
    end

    def test_a_reader_page_uses_the_expanded_day_index_for_that_reader
      @reader.mark_day_complete!(1)

      get "#{mount}/readers/#{@reader.id}"

      assert_select 'details.b270-index' do
        assert_select 'summary', text: 'View all 270 days'
        assert_select 'a.b270-cell.complete', text: '1', count: 1
      end
      assert_select 'details.b270-index[open]', count: 1
    end

    def test_an_unknown_reader_redirects_rather_than_erroring
      get "#{mount}/readers/999999"

      assert_response :redirect
    end

    def test_a_reader_page_shows_their_recent_reflections
      @reader.comments.create!(day: 1, body: 'A reflection of mine')
      get "#{mount}/readers/#{@reader.id}"

      assert_match(%r{A reflection of mine}, response.body)
    end

    def test_a_hidden_reflection_is_not_shown_on_their_page
      @reader.comments.create!(day: 1, body: 'Visible here')
      hidden = @reader.comments.create!(day: 2, body: 'Hidden here')
      hidden.hide!

      get "#{mount}/readers/#{@reader.id}"

      assert_match(%r{Visible here}, response.body)
      refute_match(%r{Hidden here}, response.body)
    end

    def test_reflections_come_before_the_day_grid_on_a_reader_page
      @reader.comments.create!(day: 1, body: 'An early thought')
      get "#{mount}/readers/#{@reader.id}"

      assert_response :success
      assert_operator response.body.index('An early thought'), :<,
                      response.body.index('class="b270-grid"'),
                      'reflections should read before the 270-day grid'
    end

    def test_a_reader_page_offers_no_moderation_controls
      @reader.comments.create!(day: 1, body: 'Not yours to hide')
      get "#{mount}/readers/#{@reader.id}"

      refute_match(%r{Hide</button>|>Hide<}, response.body,
                   'hide and restore belong to the admin panel only')
    end

    def test_a_reader_with_no_reflections_says_so
      get "#{mount}/readers/#{@reader.id}"

      assert_match(%r{No reflections yet}, response.body)
    end
  end
end
