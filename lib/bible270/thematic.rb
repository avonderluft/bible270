# frozen_string_literal: true

module Bible270
  # Fixed plan with one checkoff per day; themes follow plan days, not weekdays.
  module Thematic
    DAYS = 365
    KEY = 'thematic'
    NAME = '7 day Thematic'

    TRACK_KEY = 'reading'
    TRACKS = {
      TRACK_KEY => { key: TRACK_KEY, label: 'Reading', color: '#315d8a' }.freeze
    }.freeze

    THEMES = [
      'Poetical & Wisdom Books',
      'The Pentateuch (The Law)',
      'The Gospels & Acts',
      'History',
      'Historical Writings & Minor Prophets',
      'Letters, Epistles & Revelation',
      'Major Prophets'
    ].freeze

    REFERENCES = File.foreach(File.expand_path('../../config/thematic.txt', __dir__), chomp: true).filter_map do |row|
      next if row.empty? || row.start_with?('#')

      row.freeze
    end.freeze
    private_constant :TRACK_KEY, :THEMES, :REFERENCES

  module_function

    def readings_for(day)
      return unless valid_day?(day)

      { TRACK_KEY => REFERENCES[day - 1] }
    end

    def theme_for(day) = valid_day?(day) ? THEMES[(day - 1) % THEMES.size] : nil

    def tracks_for(day) = valid_day?(day) ? TRACKS : {}

    def all_tracks = TRACKS

    def track_info(track) = all_tracks[track.to_s.strip]

    def present_tracks(day) = tracks_for(day).keys

    def required_track_count(day) = present_tracks(day).size

    def track_days(track, days: DAYS)
      track_info(track) ? days.clamp(0, DAYS) : 0
    end

    def parts_for(day, track)
      return [] unless valid_day?(day) && track.to_s == TRACK_KEY

      [REFERENCES[day - 1]]
    end

    def part_count(day, track) = parts_for(day, track).size

    def valid_part?(day, track, part)
      part.is_a?(Integer) && part >= 0 && part < part_count(day, track)
    end

    def total_parts(day) = part_count(day, TRACK_KEY)

    def valid_day?(day) = day.is_a?(Integer) && day.between?(1, DAYS)
    private_class_method :valid_day?
  end
end
