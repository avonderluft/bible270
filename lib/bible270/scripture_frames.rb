# frozen_string_literal: true

require 'yaml'
require 'bible270/translations'
require 'bible270/scripture_frame_rotation'

module Bible270
  module ScriptureFrames
    Entry = Struct.new(:id, :reference, :translation, :text, :attribution, keyword_init: true)
    OTHER_QUOTATION = 'OTHER'
    THEME_PASSAGES = {
      'moonlight' => 'default:psalm-8-3-4',
      'cedar' => 'default:psalm-92-12-14',
      'papyrus' => 'default:revelation-5-9',
      'meadow' => 'default:matthew-6-28-30',
      'ocean' => 'default:psalm-95-5',
      'forest' => 'default:psalm-1-1-3-nkjv'
    }.freeze
    BUNDLED_PATH = File.expand_path('../../config/scripture_frames.yml', __dir__)
    LIMITS = { 'reference' => 200, 'translation' => 40, 'text' => 4000, 'attribution' => 500 }.freeze
    DISABLED_DEFAULT_PREFIX = 'scripture-frame-disabled:'
    DEFAULT_ID_PATTERN = %r{\Adefault:[a-z0-9]+(?:-[a-z0-9]+)*\z}
    DEFAULT_SETTINGS_UNAVAILABLE = 'Default Scripture frame settings are unavailable. Connect the database and run pending migrations, then try again.'
    # Translation choices need not have a passage in the bundled catalog.
    ADDITIONAL_ATTRIBUTIONS = {
      'LSB' => 'LSB © 2021 The Lockman Foundation.',
      'KJV' => nil,
      'CSB' => 'CSB © 2017 Holman Bible Publishers.',
      'NIV' => 'NIV © 1973, 1978, 1984, 2011 Biblica, Inc.',
      'YLT' => nil
    }.freeze
    private_constant :BUNDLED_PATH, :LIMITS, :ADDITIONAL_ATTRIBUTIONS,
                     :DISABLED_DEFAULT_PREFIX, :DEFAULT_ID_PATTERN, :DEFAULT_SETTINGS_UNAVAILABLE

  module_function

    def defaults
      bundled = load_catalog(BUNDLED_PATH)
      path = Bible270.config.scripture_frames_path
      return bundled if path.nil?

      begin
        entries = load_catalog(path)
        metadata = catalog_attributions(bundled + entries)
        entries.each { |entry| entry.attribution = metadata[entry.translation] }
      rescue Psych::Exception, SystemCallError, IOError, ArgumentError, EncodingError => e
        # Do not log YAML contents, host paths, or parser messages containing input.
        Rails.logger.warn("[bible270] invalid Scripture frame catalog (#{e.class}); using bundled defaults") if defined?(Rails) && Rails.logger
        bundled
      end
    end

    def translation_attributions
      catalog_attributions(load_catalog(BUNDLED_PATH) + defaults)
    end

    def translations
      available = translation_attributions.keys
      preference_order = Translations.codes + Translations::VERSIONS.keys + ADDITIONAL_ATTRIBUTIONS.keys
      ordered = preference_order.uniq & available
      ordered + (available - ordered).sort
    end

    def translation_options
      translations.map { |code| [code, code] } + [['Other quotation', OTHER_QUOTATION]]
    end

    def quotation?(code)
      code.to_s.strip.upcase == OTHER_QUOTATION
    end

    def attribution_for(code)
      return nil if quotation?(code)

      translation_attributions[code.to_s.strip.upcase]
    end

    def in_biblical_order(frames)
      frames.each_with_index.sort_by do |frame, index|
        position = reference_position(frame.reference) unless quotation?(frame.translation)
        group = if quotation?(frame.translation)
                  2
                elsif position
                  0
                else
                  1
                end
        [group, *(position || [0, 0, 0]), index]
      end.map(&:first)
    end

    def reference_position(reference)
      match = reference.to_s.match(%r{\A\s*([1-3]?\s*[[:alpha:]][[:alpha:]\s.]*?)\s+(\d+)(?:[:.](\d+))?})
      return unless match

      name = match[1].downcase.delete(' .')
      books = Versification::VERSES.keys
      book_index = books.each_index.find do |index|
        aliases = [books[index].downcase.delete(' '), Translations::BLUE_LETTER_BOOK_CODES[index],
                   Translations::BIBLE_COM_BOOK_CODES[index].downcase]
        aliases << 'psalms' if books[index] == 'Psalm'
        aliases.include?(name)
      end
      if book_index.nil? && name.length >= 3
        candidates = books.each_index.select { |index| books[index].downcase.delete(' ').start_with?(name) }
        book_index = candidates.first if candidates.one?
      end
      return unless book_index

      [book_index, match[2].to_i, match[3]&.to_i || 1]
    end
    private_class_method :reference_position

    def custom_available?
      return false unless defined?(Bible270::ScriptureFrame)

      Bible270::ScriptureFrame.table_exists?
    rescue ActiveRecord::NoDatabaseError, ActiveRecord::ConnectionNotEstablished
      false
    end

    def default_settings_available?
      return false unless defined?(Bible270::Setting)

      Bible270::Setting.table_exists?
    rescue ActiveRecord::StatementInvalid, ActiveRecord::ConnectionNotEstablished
      false
    end

    def disabled_default_ids(frames = defaults)
      initially_disabled = THEME_PASSAGES.values & frames.map(&:id)
      return initially_disabled unless default_settings_available?

      overrides = Bible270::Setting.where('key LIKE ?', "#{DISABLED_DEFAULT_PREFIX}%").pluck(:key, :value).to_h do |key, value|
        [key.delete_prefix(DISABLED_DEFAULT_PREFIX), value]
      end
      explicitly_disabled = overrides.keys.select { |id| overrides[id] == 'true' && id.match?(DEFAULT_ID_PATTERN) }
      (initially_disabled.reject { |id| overrides[id] == 'false' } | explicitly_disabled)
    rescue ActiveRecord::StatementInvalid, ActiveRecord::ConnectionNotEstablished
      initially_disabled
    end

    def set_default_enabled!(id, enabled:)
      unless id.is_a?(String) && defaults.any? { |frame| frame.id == id }
        raise ArgumentError, 'Unknown default Scripture frame ID'
      end
      raise ArgumentError, 'enabled must be true or false' unless true.equal?(enabled) || false.equal?(enabled)
      raise ArgumentError, DEFAULT_SETTINGS_UNAVAILABLE unless default_settings_available?

      key = "#{DISABLED_DEFAULT_PREFIX}#{id}"
      if enabled && !THEME_PASSAGES.value?(id)
        Bible270::Setting.where(key: key).delete_all
      else
        value = (!enabled).to_s
        default_disable_setting(key, value).update!(value: value)
      end
    rescue ActiveRecord::StatementInvalid, ActiveRecord::ConnectionNotEstablished
      raise ArgumentError, DEFAULT_SETTINGS_UNAVAILABLE, cause: nil
    end

    def default_disable_setting(key, value)
      Bible270::Setting.find_by(key: key) || Bible270::Setting.create_or_find_by!(key: key) { |setting| setting.value = value }
    rescue ActiveRecord::RecordInvalid => e
      # The uniqueness validator can observe a concurrent insert before the DB constraint does.
      raise unless e.record.errors.of_kind?(:key, :taken)

      Bible270::Setting.find_by!(key: key)
    end
    private_class_method :default_disable_setting

    def enabled_default(id)
      frame = defaults.find { |entry| entry.id == id }
      frame if frame && !disabled_default_ids([frame]).include?(id)
    end

    def random(exclude: nil, reader: nil, session: nil)
      frames = defaults
      disabled_ids = disabled_default_ids(frames)
      pool = frames.reject { |frame| disabled_ids.include?(frame.id) }
      if custom_available?
        pool += Bible270::ScriptureFrame.enabled.map do |frame|
          Entry.new(id: "custom:#{frame.id}", reference: frame.reference,
                    translation: frame.translation, text: frame.text, attribution: frame.attribution)
        end
      end
      return ScriptureFrameRotation.select(pool, reader: reader, session: session, exclude: exclude) if reader || session

      pool = pool.reject { |frame| frame.id == exclude } if pool.length > 1 && exclude.is_a?(String)
      pool.sample
    end

    def load_catalog(path)
      source = File.read(path, encoding: 'UTF-8')
      raise ArgumentError, 'ERB is not supported' if source.include?('<%')

      rows = YAML.safe_load(source, permitted_classes: [], permitted_symbols: [], aliases: false)
      raise ArgumentError, 'Expected a list of Scripture frames' unless rows.is_a?(Array)

      entries = rows.map { |row| build_entry(row) }
      raise ArgumentError, 'Duplicate Scripture frame IDs' unless entries.map(&:id).uniq.length == entries.length

      catalog_attributions(entries)
      entries
    end
    private_class_method :load_catalog

    def catalog_attributions(entries)
      entries.each_with_object(ADDITIONAL_ATTRIBUTIONS.dup) do |entry, metadata|
        existing = metadata[entry.translation]
        if existing && entry.attribution && existing != entry.attribution
          raise ArgumentError, 'Conflicting translation attributions'
        end

        metadata[entry.translation] = existing || entry.attribution
      end
    end
    private_class_method :catalog_attributions

    def build_entry(row)
      raise ArgumentError, 'Expected a Scripture frame mapping' unless row.is_a?(Hash)
      raise ArgumentError, 'Unknown Scripture frame fields' unless (row.keys - (LIMITS.keys + ['id'])).empty?

      id = row['id']
      raise ArgumentError, 'Expected a stable slug ID' unless id.is_a?(String) && id.match?(%r{\A[a-z0-9]+(?:-[a-z0-9]+)*\z})

      attributes = LIMITS.to_h do |field, maximum|
        [field.to_sym, normalize_field(row[field], field, maximum)]
      end
      Entry.new(id: "default:#{id}", **attributes)
    end
    private_class_method :build_entry

    def normalize_field(value, field, maximum)
      return nil if field == 'attribution' && value.nil?

      raise ArgumentError, 'Expected plaintext fields' unless value.is_a?(String)

      value = value.gsub("\r\n", "\n").strip
      value = value.upcase if field == 'translation'
      raise ArgumentError, 'Invalid Scripture frame field length' if value.length > maximum || (field != 'attribution' && value.empty?)

      field == 'attribution' && value.empty? ? nil : value
    end
    private_class_method :normalize_field
  end
end
