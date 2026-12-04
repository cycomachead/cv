# frozen_string_literal: true

require_relative 'test_helper'
require 'tmpdir'
require 'kramdown'
require 'kramdown-parser-gfm'

class TeachingTest < Minitest::Test
  RAW = {
    'courses' => [
      { 'code' => 'CS 1 / DATA 1', 'title' => 'Intro', 'units' => 4 },
      { 'code' => 'CS 2', 'title' => 'Seminar', 'units' => 1 },
      { 'code' => 'CS 3', 'title' => 'Never Taught' }
    ],
    'notes' => ['* denotes courses that were co-taught.'],
    'terms' => [
      { 'term' => 'Summer 2025',
        'program' => { 'role' => 'Director', 'name' => 'Summer Program', 'note' => '9 courses' } },
      { 'term' => 'Spring 2025', 'offerings' => [
        { 'course' => 'DATA 1', 'students' => 500, 'staff' => 14 },
        { 'course' => 'CS 2', 'cotaught' => true, 'students' => 20, 'staff' => '1 TA' }
      ] },
      { 'term' => 'Fall 2024', 'offerings' => [{ 'course' => 'CS 1', 'students' => 300 }] },
      { 'term' => 'Fall 2012', 'offerings' => [{ 'course' => 'CS 1', 'role' => 'TA', 'students' => 240 }] }
    ]
  }.freeze

  def teaching(raw = RAW, **opts)
    CV::Teaching.new(raw, **opts)
  end

  def test_cross_listed_codes_resolve_to_one_course
    intro = teaching.courses.first
    assert_equal ['DATA 1', 'CS 1', 'CS 1'], intro.offerings.map(&:code)
    assert_equal ['Spring 2025', 'Fall 2024', 'Fall 2012'], intro.offerings.map { |o| o.term.name }
  end

  def test_unknown_course_is_an_error
    raw = RAW.merge('terms' => [{ 'term' => 'Fall 2024', 'offerings' => [{ 'course' => 'CS 99' }] }])
    err = assert_raises(ArgumentError) { teaching(raw) }
    assert_match(/Fall 2024 lists "CS 99"/, err.message)
  end

  def test_malformed_term_is_an_error
    raw = RAW.merge('terms' => [{ 'term' => 'Autumn 24', 'offerings' => [] }])
    assert_raises(ArgumentError) { teaching(raw) }
  end

  def test_course_history_groups_by_role_instructor_first
    intro = teaching.courses.first
    assert_equal %w[Instructor TA], intro.by_role.keys
    assert_equal "Instructor (2 terms), TA (1 term) · Fall 2012 – Spring 2025 · " \
                 "240–500 students per term", intro.summary
  end

  def test_single_offering_summary
    assert_equal 'Instructor (1 term) · Spring 2025 · 20 students', teaching.courses[1].summary
    assert_nil teaching.courses[2].summary
  end

  def test_labels
    t = teaching
    assert_equal '4 units', t.courses[0].units_label
    assert_equal '1 unit',  t.courses[1].units_label
    assert_nil t.courses[2].units_label
    assert_equal ['14 staff', '1 TA'], t.terms[1].offerings.map(&:staff_label)
  end

  # An academic year runs Fall → Spring → Summer, so Summer 2025 closes
  # 2024–25 rather than opening 2025–26. Empty years are skipped.
  def test_academic_years
    years = teaching.academic_years
    assert_equal %W[2024–25 2012–13], years.map(&:label)
    assert_equal 'Fall 2024',   years.first['Fall'].name
    assert_equal 'Spring 2025', years.first['Spring'].name
    assert_equal 'Summer 2025', years.first['Summer'].name
    assert_nil years.last['Spring']
  end

  def test_programs_group_terms_by_role
    prog = teaching.programs.first
    assert_equal 'Summer Program', prog.name
    assert_equal ['Director'], prog.roles.keys
    assert_equal ['Summer 2025'], prog.roles['Director'].map { |pt| pt.term.name }
  end

  def test_grid_cells_carry_enrollment_and_program_size
    t = teaching
    assert_equal ['DATA 1 (500)', 'CS 2* (20)'], t.terms[1].offerings.map { |o| t.offering_cell(o) }
    assert_equal 'CS 1, TA (240)', t.offering_cell(t.terms[3].offerings.first)
    assert_equal 'Director, Summer Program (9)', t.program_cell(t.terms[0])
    assert_equal ['Director, Summer Program (9)'], t.grid_cell(t.terms[0])
    assert_equal [], t.grid_cell(nil)
  end

  # A summer can be both taught and directed; neither may hide the other.
  def test_term_with_a_course_and_a_program_shows_both
    raw = RAW.merge('terms' => [{ 'term' => 'Summer 2025',
                                  'offerings' => [{ 'course' => 'CS 2', 'students' => 150 }],
                                  'program' => RAW['terms'][0]['program'] }])
    t = teaching(raw)
    assert_equal ['CS 2 (150)', 'Director, Summer Program (9)'], t.grid_cell(t.terms[0])
  end

  def test_layout_precedence_and_validation
    assert_equal CV::Teaching::DEFAULT_LAYOUT, teaching.layout
    assert_equal 'grid',  teaching(RAW.merge('layout' => 'grid')).layout
    assert_equal 'table', teaching(RAW.merge('layout' => 'grid'), layout: 'table').layout
    assert_raises(ArgumentError) { teaching(layout: 'fancy').layout }
  end

  # ---- the real data, through every layout ----

  # Where the co-taught star lands: on the term when terms hang off a course,
  # on the course code otherwise.
  def cotaught_marker(layout)
    layout == 'integrated' ? 'Spring 2026* (18)' : 'CS 169L*'
  end

  def test_real_data_resolves_and_every_course_was_taught
    t = CV::Teaching.new(CV::Data.load.teaching)
    assert_equal 48, t.terms.sum { |term| term.offerings.size }
    t.courses.each { |c| refute_empty c.offerings, "#{c.code} has no terms" }
  end

  def test_every_layout_renders_markdown_with_all_courses_and_terms
    t = CV::Teaching.new(CV::Data.load.teaching)
    Dir.mktmpdir do |dir|
      CV::Teaching::LAYOUTS.each do |layout|
        md = File.read(CV::Markdown.build(output: File.join(dir, "#{layout}.md"),
                                          teaching_layout: layout), encoding: 'UTF-8')
        t.courses.each { |c| assert_includes md, "**#{c.code}**", "#{layout}: #{c.code}" }
        assert_includes md, 'EECS Summer Program', layout
        assert_includes md, 'denotes courses that were co-taught', layout
        # Co-taught stars must survive kramdown: a bare pair of `*` on one
        # line would turn into emphasis and vanish.
        html = Kramdown::Document.new(md.sub(/\A---\n.*?\n---\n+/m, ''), input: 'GFM').to_html
        assert_includes html, cotaught_marker(layout), "#{layout}: co-taught marker lost"
      end
    end
  end

  def test_grid_layout_shows_counts_and_explains_them_under_the_table
    Dir.mktmpdir do |dir|
      md = File.read(CV::Markdown.build(output: File.join(dir, 'cv.md'),
                                        teaching_layout: 'grid'), encoding: 'UTF-8')
      assert_includes md, 'DATA C88C (500)<br>CS 169L* (18)<br>CS 302* (8)'
      assert_includes md, 'Faculty Co-Director, EECS Summer Program (11)'
      assert_operator md.index(CV::Teaching::GRID_LEGEND), :>, md.index('</table>')
    end
  end

  def test_integrated_layout_puts_terms_under_each_course
    Dir.mktmpdir do |dir|
      md = File.read(CV::Markdown.build(output: File.join(dir, 'cv.md'),
                                        teaching_layout: 'integrated'), encoding: 'UTF-8')
      assert_includes md, '_Head TA, 3 terms:_ Spring 2015 (330), Fall 2014 (330), Spring 2014 (300)'
      assert_includes md, '_Faculty Director:_ Summer 2023 (10 courses)'
      refute_includes md, '### Teaching Assignments'
    end
  end

  def test_every_layout_renders_latex_with_literal_cotaught_stars
    Dir.mktmpdir do |dir|
      CV::Teaching::LAYOUTS.each do |layout|
        tex = File.read(CV::Latex.build(output: File.join(dir, 'cv.tex'),
                                        teaching_layout: layout), encoding: 'UTF-8')
        section = tex[/\\section\{Teaching.*?\\section\{Awards\}/m]
        assert_includes section, cotaught_marker(layout), layout
        # Two stars on a line used to be read as *italic* and swallowed.
        refute_match(/\\textit\{ \(/, section, layout)
      end
    end
  end
end
