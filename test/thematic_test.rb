# frozen_string_literal: true

require 'minitest/autorun'
require 'bible270/thematic'
require 'bible270/translations'
require 'bible270/versification'

class ThematicTest < Minitest::Test
  PLAN = Bible270::Thematic
  BOOKS_BY_THEME = {
    'Poetical & Wisdom Books' => ['Psalm', 'Job', 'Proverbs', 'Ecclesiastes', 'Song of Solomon'],
    'The Pentateuch (The Law)' => %w[Genesis Exodus Leviticus Numbers Deuteronomy],
    'The Gospels & Acts' => %w[John Mark Acts Matthew Luke],
    'History' => ['Joshua', 'Judges', '1 Samuel', '2 Samuel', '1 Kings', '2 Kings'],
    'Historical Writings & Minor Prophets' => [
      'Ruth', '1 Chronicles', '2 Chronicles', 'Ezra', 'Nehemiah', 'Esther', 'Lamentations', 'Hosea', 'Joel', 'Amos',
      'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah', 'Haggai', 'Zechariah', 'Malachi'
    ],
    'Letters, Epistles & Revelation' => [
      'Romans', '1 Corinthians', '2 Corinthians', 'Galatians', 'Ephesians', 'Philippians', 'Colossians', '1 Thessalonians',
      '2 Thessalonians', '1 Timothy', '2 Timothy', 'Titus', 'Philemon', 'Hebrews', 'James', '1 Peter', '2 Peter',
      '1 John', '2 John', '3 John', 'Jude', 'Revelation'
    ],
    'Major Prophets' => %w[Isaiah Jeremiah Ezekiel Daniel]
  }.freeze

  def test_catalog_identity_and_track_metadata
    assert_equal 365, PLAN::DAYS
    assert_equal 'thematic', PLAN::KEY
    assert_equal '7 day Thematic', PLAN::NAME
    assert_equal ['reading'], PLAN.all_tracks.keys

    info = PLAN.track_info(:reading)
    assert_equal 'reading', info.fetch(:key)
    assert_equal 'Reading', info.fetch(:label)
    assert_match(%r{\A#[\da-f]{6}\z}i, info.fetch(:color))
    assert_equal PLAN::DAYS, PLAN.track_days(:reading)
    assert_equal 270, PLAN.track_days(:reading, days: 270)
    assert_equal PLAN::DAYS, PLAN.track_days(:reading, days: 366)
    assert_equal 0, PLAN.track_days(:reading, days: -1)
    assert_nil PLAN.track_info(:ot)
    assert_equal 0, PLAN.track_days(:ot)
  end

  def test_first_and_last_weeks_follow_source_order
    first_week = (1..7).map { |day| PLAN.readings_for(day).fetch('reading') }
    last_week = (359..365).map { |day| PLAN.readings_for(day).fetch('reading') }

    assert_equal ['Psalm 1-7', 'Genesis 1-5', 'John 1-3', 'Joshua 1-4', 'Ruth 1-4', 'Romans 1-2', 'Isaiah 1-4'], first_week
    assert_equal ['Deuteronomy 32-34', 'Luke 24', '2 Kings 23-25', 'Malachi 1-4', 'Revelation 21-22', 'Daniel 10-12',
                  'Song of Solomon 6-8'], last_week
  end

  def test_uses_the_source_display_title_when_the_search_reference_is_invalid
    assert_equal ['Ephesians 4-6'], PLAN.parts_for(146, :reading)
    assert_equal ['Philippians 1-4'], PLAN.parts_for(153, :reading)
    assert_equal ['Colossians 1-4'], PLAN.parts_for(160, :reading)
    assert_equal ['Titus 1-3'], PLAN.parts_for(195, :reading)
  end

  def test_every_day_has_one_checkoff_on_the_same_track
    (1..PLAN::DAYS).each do |day|
      assert_equal PLAN.all_tracks, PLAN.tracks_for(day)
      assert_equal ['reading'], PLAN.present_tracks(day)
      assert_equal 1, PLAN.required_track_count(day)

      parts = PLAN.parts_for(day, :reading)
      assert_equal 1, parts.size
      assert_equal 1, PLAN.part_count(day, :reading)
      assert_equal 1, PLAN.total_parts(day)
      assert_equal({ 'reading' => parts.first }, PLAN.readings_for(day))
      assert PLAN.valid_part?(day, :reading, 0), "day #{day}"
      refute PLAN.valid_part?(day, :reading, 1), "day #{day}"
    end
  end

  def test_covers_every_chapter_exactly_once
    versification = Bible270::Versification::VERSES
    covered = Hash.new { |chapters, chapter| chapters[chapter] = [] }

    (1..PLAN::DAYS).each do |day|
      reference = PLAN.readings_for(day).fetch('reading')

      match = %r{\A(.+?) (\d+)(?:-(\d+))?\z}.match(reference)
      assert match, "Day #{day}: #{reference}"
      book, start_chapter, end_chapter = match.captures
      first = start_chapter.to_i
      last = (end_chapter || start_chapter).to_i
      assert versification.key?(book), "Day #{day}: unknown book #{book}"
      assert first.between?(1, last) && last <= versification.fetch(book).size, "Day #{day}: #{reference}"
      assert Bible270::Translations.reference_start(reference), "Day #{day}: #{reference}"
      (first..last).each { |chapter| covered[[book, chapter]] << day }
    end

    canonical_chapters = versification.flat_map { |book, counts| counts.each_index.map { |index| [book, index + 1] } }
    repeated = covered.select { |_chapter, days| days.size > 1 }
    assert_empty canonical_chapters - covered.keys
    assert_empty repeated
  end

  def test_themes_follow_the_source_cycle_for_all_plan_days
    (1..PLAN::DAYS).each do |day|
      theme = PLAN.theme_for(day)
      assert_equal BOOKS_BY_THEME.keys[(day - 1) % 7], theme, "Day #{day}"
      reference = PLAN.readings_for(day).fetch('reading')
      book = reference.sub(%r{ \d+(?:-\d+)?\z}, '')
      assert_includes BOOKS_BY_THEME.fetch(theme), book, "Day #{day}: #{reference}"
    end
  end

  def test_invalid_days_tracks_and_parts_do_not_wrap_or_coerce
    [nil, -1, 0, 366, '1', 1.0].each do |day|
      assert_nil PLAN.readings_for(day)
      assert_nil PLAN.theme_for(day)
      assert_empty PLAN.tracks_for(day)
      assert_empty PLAN.present_tracks(day)
      assert_equal 0, PLAN.required_track_count(day)
      assert_empty PLAN.parts_for(day, :reading)
      assert_equal 0, PLAN.part_count(day, :reading)
      assert_equal 0, PLAN.total_parts(day)
      refute PLAN.valid_part?(day, :reading, 0)
    end
    assert_empty PLAN.parts_for(1, :unknown)
    assert_equal 0, PLAN.part_count(1, :unknown)
    refute PLAN.valid_part?(1, :unknown, 0)
    refute PLAN.valid_part?(1, :reading, -1)
    refute PLAN.valid_part?(1, :reading, '0')
    refute PLAN.valid_part?(1, :reading, 0.0)
  end
end
