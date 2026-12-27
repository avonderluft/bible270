# frozen_string_literal: true

require 'bible270/plan'
require 'bible270/mcheyne'
require 'bible270/chronological'
require 'bible270/thematic'

module Bible270
  module Schedules
    DEFAULT_KEY = 'bible270'
    FIXED = {
      Mcheyne::KEY => Mcheyne,
      Chronological::KEY => Chronological,
      Thematic::KEY => Thematic
    }.freeze
    ALL = { DEFAULT_KEY => Plan }.merge(FIXED).freeze

    # Group days with the same number of check-offs so progress queries can
    # reject invalid part indexes in SQL without one clause per calendar day.
    def self.checkoff_groups(schedule)
      days = 1..schedule::DAYS
      schedule.all_tracks.keys.flat_map do |track|
        days.group_by { |day| schedule.part_count(day, track) }.filter_map do |count, matching|
          next unless count.positive?

          [track, 0...count, matching.size == days.size ? days : matching.freeze].freeze
        end
      end.freeze
    end
    private_class_method :checkoff_groups

    CHECKOFF_GROUPS = FIXED.values.to_h { |schedule| [schedule, checkoff_groups(schedule)] }.freeze
  end
end
