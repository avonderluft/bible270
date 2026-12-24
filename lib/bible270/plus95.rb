# frozen_string_literal: true

module Bible270
  # Fixed calendar extension. Each row (starting at calendar day 271) holds
  # Gospels & Acts, Epistles & Revelation, and Psalms & Proverbs, in that order.
  # Keep the row and passage order stable: stored checkoffs address a passage
  # by calendar day, track, and part index. Psalm 1 is already read on day 270.
  # Psalm 119 is divided at stanza boundaries; the NT favors whole chapters.
  module Plus95
    SCHEDULE = <<~READINGS
      Matthew 1–3 | Romans 1 | Psalm 2–3
      Matthew 4 | Romans 2–4 | Psalm 4
      Matthew 5 | Romans 5 | Psalm 5; Proverbs 1
      Matthew 6 | Romans 6 | Psalm 6–10
      Matthew 7 | Romans 7–8 | Proverbs 2; Psalm 11–12
      Matthew 8 | Romans 9 | Psalm 13–14; Proverbs 3; Psalm 15–16
      Matthew 9–10 | Romans 10 | Psalm 17
      Matthew 11 | Romans 11 | Psalm 18
      Matthew 12 | Romans 12–14 | Psalm 19
      Matthew 13 | Romans 15 | Proverbs 4
      Matthew 14–15 | Romans 16 | Psalm 20–21
      Matthew 16 | 1 Corinthians 1–2 | Psalm 22–24
      Matthew 17 | 1 Corinthians 3–5 | Proverbs 5; Psalm 25
      Matthew 18 | 1 Corinthians 6–8 | Psalm 26
      Matthew 19–20 | 1 Corinthians 9 | Psalm 27–29
      Matthew 21 | 1 Corinthians 10 | Proverbs 6
      Matthew 22 | 1 Corinthians 11 | Psalm 30–31
      Matthew 23; Matthew 24:1–28 | 1 Corinthians 12 | Psalm 32–33
      Matthew 24:29–51 | 1 Corinthians 13 | Proverbs 7; Psalm 34–35
      Matthew 25; Matthew 26:1–35 | 1 Corinthians 14:1–25 | Psalm 36
      Matthew 26:36–75 | 1 Corinthians 14:26–40 | Psalm 37–38
      Matthew 27:1–31 | 1 Corinthians 15 | Proverbs 8
      Matthew 27:32–66 | 1 Corinthians 16; 2 Corinthians 1 | Psalm 39–40
      Matthew 28; Mark 1 | 2 Corinthians 2 | Psalm 41–43
      Mark 2–3 | 2 Corinthians 3–4 | Proverbs 9
      Mark 4 | 2 Corinthians 5 | Psalm 44–46
      Mark 5 | 2 Corinthians 6 | Psalm 47–48; Proverbs 10
      Mark 6–7 | 2 Corinthians 7 | Psalm 49
      Mark 8 | 2 Corinthians 8–10 | Psalm 50
      Mark 9 | 2 Corinthians 11 | Psalm 51–52
      Mark 10 | 2 Corinthians 12 | Psalm 53; Proverbs 11; Psalm 54
      Mark 11 | 2 Corinthians 13; Galatians 1–2 | Psalm 55
      Mark 12–13 | Galatians 3 | Psalm 56
      Mark 14 | Galatians 4 | Psalm 57
      Mark 15 | Galatians 5–6 | Psalm 58; Proverbs 12
      Mark 16 | Ephesians 1 | Psalm 59–62; Proverbs 13
      Luke 1 | Ephesians 2 | Psalm 63
      Luke 2 | Ephesians 3 | Psalm 64–66
      Luke 3–4 | Ephesians 4 | Psalm 67
      Luke 5; Luke 6:1–19 | Ephesians 5 | Proverbs 14
      Luke 6:20–49 | Ephesians 6 | Psalm 68–69
      Luke 7 | Philippians 1 | Psalm 70–71
      Luke 8:1–39 | Philippians 2 | Psalm 72; Proverbs 15
      Luke 8:40–56 | Philippians 3–4 | Psalm 73–75
      Luke 9 | Colossians 1 | Psalm 76–77
      Luke 10; Luke 11:1–26 | Colossians 2 | Proverbs 16
      Luke 11:27–54 | Colossians 3 | Psalm 78
      Luke 12–13 | Colossians 4 | Psalm 79
      Luke 14–15 | 1 Thessalonians 1 | Psalm 80–82
      Luke 16–17 | 1 Thessalonians 2 | Proverbs 17
      Luke 18 | 1 Thessalonians 3–5 | Psalm 83
      Luke 19 | 2 Thessalonians 1–2 | Psalm 84–86
      Luke 20–21 | 2 Thessalonians 3 | Psalm 87
      Luke 22 | 1 Timothy 1 | Proverbs 18
      Luke 23:1–25 | 1 Timothy 2–5 | Psalm 88
      Luke 23:26–56 | 1 Timothy 6 | Psalm 89–90
      Luke 24 | 2 Timothy 1–2 | Psalm 91
      John 1–2 | 2 Timothy 3 | Proverbs 19
      John 3 | 2 Timothy 4; Titus 1 | Psalm 92–95
      John 4 | Titus 2 | Psalm 96; Proverbs 20; Psalm 97
      John 5 | Titus 3; Philemon 1 | Psalm 98–101
      John 6 | Hebrews 1 | Proverbs 21
      John 7 | Hebrews 2 | Psalm 102–103
      John 8 | Hebrews 3 | Psalm 104
      John 9 | Hebrews 4–5 | Psalm 105
      John 10 | Hebrews 6 | Psalm 106
      John 11 | Hebrews 7–8 | Proverbs 22
      John 12 | Hebrews 9 | Psalm 107
      John 13 | Hebrews 10 | Psalm 108–109
      John 14 | Hebrews 11–12 | Psalm 110–112
      John 15 | Hebrews 13; James 1 | Proverbs 23
      John 16 | James 2–4 | Psalm 113–114
      John 17 | James 5 | Psalm 115–116; Proverbs 24
      John 18 | 1 Peter 1 | Psalm 117–118; Psalm 119:1–16
      John 19–20 | 1 Peter 2 | Psalm 119:17–40
      John 21; Acts 1 | 1 Peter 3–5 | Psalm 119:41–56
      Acts 2–3 | 2 Peter 1 | Psalm 119:57–80
      Acts 4 | 2 Peter 2–3; 1 John 1 | Psalm 119:81–112
      Acts 5–6 | 1 John 2 | Psalm 119:113–144
      Acts 7 | 1 John 3 | Psalm 119:145–176; Psalm 120
      Acts 8 | 1 John 4–5 | Proverbs 25; Psalm 121
      Acts 9 | 2 John 1; 3 John 1 | Psalm 122–125; Proverbs 26
      Acts 10–11 | Jude 1 | Psalm 126–128
      Acts 12–13 | Revelation 1 | Psalm 129–130
      Acts 14 | Revelation 2–4 | Proverbs 27; Psalm 131
      Acts 15 | Revelation 5–8 | Psalm 132
      Acts 16 | Revelation 9 | Psalm 133–135; Proverbs 28
      Acts 17–18 | Revelation 10–11 | Psalm 136
      Acts 19–20 | Revelation 12 | Psalm 137–138
      Acts 21 | Revelation 13 | Psalm 139–140; Proverbs 29
      Acts 22–23 | Revelation 14 | Psalm 141–143
      Acts 24–25 | Revelation 15–16 | Psalm 144–145
      Acts 26 | Revelation 17–18 | Proverbs 30; Psalm 146
      Acts 27 | Revelation 19–20 | Psalm 147–149
      Acts 28 | Revelation 21–22 | Psalm 150; Proverbs 31
    READINGS
    private_constant :SCHEDULE

    READINGS = SCHEDULE.lines.map do |row|
      ga, ep, pp = row.chomp.split(' | ')
      { 'ga' => ga.freeze, 'ep' => ep.freeze, 'pp' => pp.freeze }.freeze
    end.freeze

    # A joined summary is display text, not necessarily a single valid link.
    # Expand whole chapter ranges, but keep verse ranges as one passage each.
    PARTS = READINGS.map do |day|
      day.transform_values do |summary|
        summary.split('; ').flat_map do |reference|
          range = reference.match(%r{\A(.+) (\d+)–(\d+)\z})
          next [reference.freeze] unless range

          book, first, last = range.captures
          (first.to_i..last.to_i).map { |chapter| "#{book} #{chapter}".freeze }
        end.freeze
      end.freeze
    end.freeze
  end
end
