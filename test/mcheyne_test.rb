# frozen_string_literal: true

require 'minitest/autorun'
require 'bible270/mcheyne'
require 'bible270/translations'

class McheyneTest < Minitest::Test
  PLAN = Bible270::Mcheyne
  TRACKS = %w[family secret].freeze

  def test_catalog_identity_and_track_metadata
    assert_equal 365, PLAN::DAYS
    assert_equal 'mcheyne', PLAN::KEY
    assert_equal 'M’Cheyne', PLAN::NAME
    assert_equal TRACKS, PLAN.all_tracks.keys

    { family: 'Morning', secret: 'Evening' }.each do |track, label|
      info = PLAN.track_info(track)
      assert_equal track.to_s, info.fetch(:key)
      assert_equal label, info.fetch(:label)
      assert_match(%r{\A#[\da-f]{6}\z}i, info.fetch(:color))
      assert_equal PLAN::DAYS, PLAN.track_days(track)
      assert_equal 270, PLAN.track_days(track, days: 270)
      assert_equal PLAN::DAYS, PLAN.track_days(track, days: 366)
    end
    assert_nil PLAN.track_info(:ot)
    assert_equal 0, PLAN.track_days(:ot)
  end

  def test_calendar_samples_keep_the_source_order
    assert_equal({ 'family' => 'Genesis 1; Matthew 1', 'secret' => 'Ezra 1; Acts 1' }, PLAN.readings_for(1))
    assert_equal ['Joshua 4', 'Psalm 129-131'], PLAN.parts_for(183, :family)
    assert_equal ['Isaiah 64', 'Matthew 12'], PLAN.parts_for(183, :secret)
    assert_equal ['2 Chronicles 36', 'Revelation 22'], PLAN.parts_for(365, :family)
    assert_equal ['Malachi 4', 'John 21'], PLAN.parts_for(365, :secret)
  end

  def test_source_ranges_and_nonconsecutive_chapters_are_single_passages
    assert_equal ['Exodus 11:1-12:20', 'Luke 14'], PLAN.parts_for(59, :family)
    assert_equal ['Exodus 12:21-50', 'Luke 15'], PLAN.parts_for(60, :family)
    assert_equal ['Exodus 13', 'Luke 16'], PLAN.parts_for(61, :family)
    assert_equal ['Jeremiah 36,45', 'Psalm 9'], PLAN.parts_for(220, :secret)
  end

  def test_every_calendar_day_has_four_linkable_checkoffs
    days = 1..PLAN::DAYS
    assert_equal(1460, days.sum { |day| PLAN.total_parts(day) })

    days.each do |day|
      assert_equal PLAN.all_tracks, PLAN.tracks_for(day)
      assert_equal TRACKS, PLAN.present_tracks(day)
      assert_equal 2, PLAN.required_track_count(day)
      assert_equal 4, PLAN.total_parts(day)

      readings = PLAN.readings_for(day)
      assert_equal TRACKS, readings.keys
      TRACKS.each do |track|
        parts = PLAN.parts_for(day, track)
        assert_equal 2, PLAN.part_count(day, track), "day #{day}, #{track}"
        assert_equal parts.join('; '), readings.fetch(track)
        parts.each_with_index do |reference, index|
          assert PLAN.valid_part?(day, track, index), "day #{day}, #{track}, part #{index}"
          assert Bible270::Translations.reference_start(reference), reference
        end
        refute PLAN.valid_part?(day, track, 2)
      end
    end
  end

  def test_invalid_days_tracks_and_parts_do_not_wrap_or_coerce
    [nil, -1, 0, 366, '1', 1.0].each do |day|
      assert_nil PLAN.readings_for(day)
      assert_empty PLAN.tracks_for(day)
      assert_empty PLAN.present_tracks(day)
      assert_equal 0, PLAN.required_track_count(day)
      assert_empty PLAN.parts_for(day, :family)
      assert_equal 0, PLAN.total_parts(day)
      refute PLAN.valid_part?(day, :family, 0)
    end
    assert_empty PLAN.parts_for(1, :unknown)
    assert_equal 0, PLAN.part_count(1, :unknown)
    refute PLAN.valid_part?(1, :unknown, 0)
    refute PLAN.valid_part?(1, :family, -1)
    refute PLAN.valid_part?(1, :family, '0')
  end
end
