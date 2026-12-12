# frozen_string_literal: true

require 'pathname'

module CV
  ROOT = Pathname.new(File.expand_path('..', __dir__))
  DATA_DIR     = ROOT.join('data')
  TEMPLATE_DIR = ROOT.join('templates')
  BUILD_DIR    = ROOT.join('build')
  BIB_FILE     = ROOT.join('personal.bib')

  autoload :Macros,   'cv/macros'
  autoload :Bib,      'cv/bib'
  autoload :Data,     'cv/data'
  autoload :Teaching, 'cv/teaching'
  autoload :Renderer, 'cv/renderer'
  autoload :Markdown, 'cv/markdown'
  autoload :Latex,    'cv/latex'
  autoload :Sidebar,  'cv/sidebar'
  autoload :Preview,  'cv/preview'
end
