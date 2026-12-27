# frozen_string_literal: true

module Bible270
  # Fixed calendar plan; it does not use the Bible270 verse-balancing rules.
  module Mcheyne
    DAYS = 365
    KEY = 'mcheyne'
    NAME = 'M’Cheyne'

    TRACKS = {
      'family' => { key: 'family', label: 'Morning', color: '#315d8a' }.freeze,
      'secret' => { key: 'secret', label: 'Evening', color: '#704981' }.freeze
    }.freeze

    PARTS = File.foreach(File.expand_path('../../config/mcheyne.txt', __dir__), chomp: true).filter_map do |row|
      next if row.empty? || row.start_with?('#')

      first_family, second_family, first_secret, second_secret = row.split(' | ').each(&:freeze)
      {
        'family' => [first_family, second_family].freeze,
        'secret' => [first_secret, second_secret].freeze
      }.freeze
    end.freeze
    private_constant :PARTS

  module_function

    # Summaries are display text; parts_for gives the individual passages.
    def readings_for(day)
      return unless valid_day?(day)

      PARTS[day - 1].transform_values { |parts| parts.join('; ') }
    end

    def tracks_for(day) = valid_day?(day) ? TRACKS : {}

    def all_tracks = TRACKS

    def track_info(track) = all_tracks[track.to_s.strip]

    def present_tracks(day) = tracks_for(day).keys

    def required_track_count(day) = present_tracks(day).size

    def track_days(track, days: DAYS)
      track_info(track) ? days.clamp(0, DAYS) : 0
    end

    # A source passage is one checkoff even if it spans several chapters.
    def parts_for(day, track)
      return [] unless valid_day?(day)

      PARTS[day - 1][track.to_s]&.dup || []
    end

    def part_count(day, track) = parts_for(day, track).size

    def valid_part?(day, track, part)
      part.is_a?(Integer) && part >= 0 && part < part_count(day, track)
    end

    def total_parts(day)
      return 0 unless valid_day?(day)

      PARTS[day - 1].values.sum(&:size)
    end

    def valid_day?(day) = day.is_a?(Integer) && day.between?(1, DAYS)
    private_class_method :valid_day?
  end
end
