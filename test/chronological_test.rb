# frozen_string_literal: true

require 'minitest/autorun'
require 'bible270/chronological'
require 'bible270/translations'

class ChronologicalTest < Minitest::Test
  PLAN = Bible270::Chronological

  def test_catalog_identity_and_track_metadata
    assert_equal 365, PLAN::DAYS
    assert_equal 'chronological', PLAN::KEY
    assert_equal 'Chronological Bible in a Year', PLAN::NAME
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

  def test_calendar_boundaries_and_source_order
    assert_equal({ 'reading' => 'Genesis 1-3' }, PLAN.readings_for(1))
    assert_equal ['Genesis 4-7'], PLAN.parts_for(2, :reading)
    assert_equal ['Job 1-5'], PLAN.parts_for(4, :reading)
    assert_equal({ 'reading' => 'Obadiah 1; Psalm 82-83' }, PLAN.readings_for(182))
    assert_equal ['2 Kings 1-4'], PLAN.parts_for(183, :reading)
    assert_equal ['Jude 1', '2 Peter 1-3'], PLAN.parts_for(359, :reading)
    assert_equal ['Revelation 12-18'], PLAN.parts_for(364, :reading)
    assert_equal({ 'reading' => 'Revelation 19-22' }, PLAN.readings_for(365))
  end

  def test_each_source_entry_is_one_checkoff_even_when_it_spans_chapters
    assert_equal ['Psalm 6', 'Psalm 8-10', 'Psalm 14', 'Psalm 16', 'Psalm 19', 'Psalm 21'], PLAN.parts_for(112, :reading)
    assert_equal ['2 Samuel 5:1-10', '1 Chronicles 11-12'], PLAN.parts_for(121, :reading)
    assert_equal ['2 Samuel 5:11-6:23', '1 Chronicles 13-16'], PLAN.parts_for(124, :reading)
  end

  def test_source_repeat_is_preserved
    assert_includes PLAN.parts_for(286, :reading), 'Luke 11'
    assert_includes PLAN.parts_for(298, :reading), 'Luke 10-11'
  end

  def test_all_504_source_parts_are_linkable_and_checkable
    days = 1..PLAN::DAYS
    assert_equal(504, days.sum { |day| PLAN.total_parts(day) })

    days.each do |day|
      assert_equal PLAN.all_tracks, PLAN.tracks_for(day)
      assert_equal ['reading'], PLAN.present_tracks(day)
      assert_equal 1, PLAN.required_track_count(day)

      parts = PLAN.parts_for(day, :reading)
      refute_empty parts, "day #{day}"
      assert_equal parts.size, PLAN.part_count(day, :reading)
      assert_equal parts.size, PLAN.total_parts(day)
      assert_equal({ 'reading' => parts.join('; ') }, PLAN.readings_for(day))
      parts.each_with_index do |reference, index|
        assert PLAN.valid_part?(day, :reading, index), "day #{day}, part #{index}"
        assert Bible270::Translations.reference_start(reference), reference
      end
      refute PLAN.valid_part?(day, :reading, parts.size)
    end
  end

  def test_invalid_days_tracks_and_parts_do_not_wrap_or_coerce
    [nil, -1, 0, 366, '1', 1.0].each do |day|
      assert_nil PLAN.readings_for(day)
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
