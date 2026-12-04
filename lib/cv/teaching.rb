# frozen_string_literal: true

module CV
  # Read model over data/teaching.yml. The YAML records each term once, with
  # the courses offered in it; this class cross-links those offerings to the
  # course catalogue so a template can ask the question either way round —
  # "what ran in Fall 2024?" (Term#offerings) or "when was CS 169A taught?"
  # (Course#offerings) — and lays the terms out by academic year.
  #
  # Everything here returns plain text or numbers. Templates still pass
  # strings through `h()` for the output format.
  class Teaching
    LAYOUTS        = %w[integrated table grid list].freeze
    DEFAULT_LAYOUT = 'grid'
    DEFAULT_ROLE   = 'Instructor'
    # Position within an academic year, which runs Fall → Spring → Summer.
    SEASONS        = %w[Fall Spring Summer].freeze
    # Position within a calendar year, for chronological sorting.
    CALENDAR       = %w[Spring Summer Fall].freeze
    EN_DASH        = "–"
    # Printed under the academic-year grid to explain its "(N)" suffixes.
    GRID_LEGEND    = 'Numbers in parentheses are enrollment; for the EECS Summer ' \
                     'Program, the number of courses offered.'

    Term = Struct.new(:name, :season, :year, :offerings, :program) do
      # Sortable chronologically: [2025, 2] for Fall 2025.
      def order
        [year, CALENDAR.index(season)]
      end

      # The year the academic year *starts* in — Fall 2025, Spring 2026 and
      # Summer 2026 all belong to 2025.
      def academic_year
        season == 'Fall' ? year : year - 1
      end
    end

    Offering = Struct.new(:term, :course, :code, :role, :cotaught, :students, :staff) do
      def instructor?
        role == DEFAULT_ROLE
      end

      # "14 staff" for a bare count, the YAML text ("1 TA") otherwise.
      def staff_label
        return nil if staff.nil?
        staff.is_a?(Integer) ? "#{staff} staff" : staff.to_s
      end
    end

    Course = Struct.new(:code, :title, :units, :description, :url, :offerings) do
      def units_label
        return nil if units.nil?
        "#{units} #{units.to_s.strip == '1' ? 'unit' : 'units'}"
      end

      # Offerings grouped by role, instructor first: { "Instructor" => [...] }.
      def by_role
        offerings.group_by(&:role)
                 .sort_by { |role, _| role == DEFAULT_ROLE ? 0 : 1 }.to_h
      end

      # "Fall 2019 – Spring 2026", or just the term when there is only one.
      def span
        terms = offerings.map(&:term).uniq.sort_by(&:order)
        return nil if terms.empty?
        [terms.first.name, terms.last.name].uniq.join(" #{EN_DASH} ")
      end

      # "240–550 students per term" — nil when no enrollment is recorded.
      def enrollment
        counts = offerings.map(&:students).compact
        return nil if counts.empty?
        range = [counts.min, counts.max].uniq.join(EN_DASH)
        offerings.size > 1 ? "#{range} students per term" : "#{range} students"
      end

      # One-line history: "Instructor (13 terms) · Fall 2019 – Spring 2026 ·
      # 240–550 students per term".
      def summary
        return nil if offerings.empty?
        roles = by_role.map { |role, list| "#{role} (#{Teaching.count_terms(list.size)})" }
        [roles.join(', '), span, enrollment].compact.join(' · ')
      end
    end

    Program     = Struct.new(:name, :roles) # roles: { "Faculty Director" => [ProgramTerm] }
    ProgramTerm = Struct.new(:term, :note)
    Year        = Struct.new(:start, :terms) do # terms: { "Fall" => Term, ... }
      def label
        "#{start}#{EN_DASH}#{(start + 1).to_s[-2..]}"
      end

      def [](season)
        terms[season]
      end
    end

    def self.count_terms(n)
      "#{n} #{n == 1 ? 'term' : 'terms'}"
    end

    attr_reader :courses, :terms, :notes

    # `layout:` overrides both the CV_TEACHING_LAYOUT environment variable and
    # the YAML `layout:` key; it exists so the tests and comparison builds can
    # pin one without touching either.
    def initialize(raw, layout: nil)
      @raw     = raw || {}
      @layout  = layout
      @notes   = Array(@raw['notes'])
      @courses = Array(@raw['courses']).map do |c|
        Course.new(c['code'], c['title'], c['units'], c['description'], c['url'], [])
      end
      @terms = Array(@raw['terms']).map { |t| build_term(t) }
    end

    def layout
      name = (@layout || ENV['CV_TEACHING_LAYOUT'] || @raw['layout'] || DEFAULT_LAYOUT).to_s
      return name if LAYOUTS.include?(name)
      raise ArgumentError,
            "Unknown teaching layout #{name.inspect} — expected one of #{LAYOUTS.join(', ')}"
    end

    # Programs directed rather than courses taught, grouped by program and
    # then by role, in the order they first appear (newest first).
    def programs
      grouped = Hash.new { |h, k| h[k] = Hash.new { |r, role| r[role] = [] } }
      terms.each do |t|
        next unless (p = t.program)
        grouped[p['name']][p['role']] << ProgramTerm.new(t, p['note'])
      end
      grouped.map { |name, roles| Program.new(name, roles) }
    end

    # Academic years that have any teaching in them, newest first. Years with
    # nothing recorded are skipped rather than shown as empty rows.
    def academic_years
      terms.group_by(&:academic_year)
           .sort_by { |start, _| -start }
           .map { |start, list| Year.new(start, list.to_h { |t| [t.season, t] }) }
    end

    # A course as it appears in an academic-year grid cell:
    # "CS 169L* (18)", or "CS 10, Head TA (330)" when not the instructor.
    def offering_cell(offering)
      cell = "#{offering.code}#{'*' if offering.cotaught}"
      cell += ", #{offering.role}" unless offering.instructor?
      cell += " (#{offering.students})" if offering.students
      cell
    end

    # The lines of one academic-year grid cell: the term's courses, then any
    # program directed that term. Empty for a term with nothing recorded.
    def grid_cell(term)
      return [] if term.nil?
      lines = term.offerings.map { |o| offering_cell(o) }
      lines << program_cell(term) if term.program
      lines
    end

    # A directed program in a grid cell, with the number of courses it ran
    # (the leading count of the YAML `note:`, e.g. "10 courses"):
    # "Faculty Co-Director, EECS Summer Program (10)".
    def program_cell(term)
      prog  = term.program
      count = prog['note'].to_s[/\d+/]
      "#{prog['role']}, #{prog['name']}#{" (#{count})" if count}"
    end


    private

    def build_term(raw)
      season, year = raw['term'].to_s.split(' ', 2)
      unless SEASONS.include?(season) && year.to_s.match?(/\A\d{4}\z/)
        raise ArgumentError, "teaching.yml: can't read term #{raw['term'].inspect} " \
                             '(expected e.g. "Fall 2025")'
      end
      term = Term.new(raw['term'], season, year.to_i, [], raw['program'])
      Array(raw['offerings']).each do |o|
        course   = find_course(o['course'], raw['term'])
        offering = Offering.new(term, course, o['course'], o['role'] || DEFAULT_ROLE,
                                o['cotaught'] ? true : false, o['students'], o['staff'])
        term.offerings << offering
        course.offerings << offering
      end
      term
    end

    # An offering may name the full course code or either half of a
    # cross-listed one, so "DATA C88C" finds "CS 88 / DATA C88C".
    def find_course(code, term)
      courses.find { |c| c.code == code || c.code.split(' / ').include?(code) } or
        raise ArgumentError, "teaching.yml: #{term} lists #{code.inspect}, " \
                             'which matches no entry under courses:'
    end
  end
end
