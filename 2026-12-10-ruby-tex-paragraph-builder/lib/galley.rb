# frozen_string_literal: true

require_relative 'galley/nodes'
require_relative 'galley/tfm'
require_relative 'galley/params'
require_relative 'galley/show'
require_relative 'galley/patterns'
require_relative 'galley/pack'
require_relative 'galley/linebreak'
require_relative 'galley/builder'
require_relative 'galley/pdf'

# Galley: TeX's paragraph builder, reimplemented in Ruby.
module Galley
  TEXMF = '/usr/share/texlive/texmf-dist'

  def self.find(name, *dirs)
    dirs.each do |d|
      path = File.join(d, name)
      return path if File.exist?(path)
    end
    hit = `kpsewhich #{name} 2>/dev/null`.strip
    return hit unless hit.empty?

    raise "cannot find #{name}; set GALLEY_TFM / GALLEY_PATTERNS"
  end

  # Holds fonts and patterns; typesets plain-TeX-subset source into
  # vertical lists of justified lines.
  class Typesetter
    attr_reader :fonts, :patterns, :log
    attr_accessor :vbox_lines # override the source line numbers in reports

    def initialize(tfm_dir: nil, patterns: nil)
      tfm_dir ||= ENV['GALLEY_TFM'] || File.dirname(Galley.find('cmr10.tfm', "#{TEXMF}/fonts/tfm/public/cm"))
      pat = patterns || ENV['GALLEY_PATTERNS'] || Galley.find('hyphen.tex', "#{TEXMF}/tex/generic/hyphen")
      @fonts = Builder.load_plain_fonts(tfm_dir)
      @patterns = Patterns.load(pat)
      @builder = Builder.new(@fonts)
    end

    # Typeset every paragraph of src inside one \vbox; returns
    # [vbox, log_text, results].
    # With greedy: true the paragraphs are broken first-fit instead.
    def vbox(src, params = Params.new, log: Log.new, greedy: false)
      params = params.dup # assignments inside a \vbox are local to it
      vlist = Pack::VList.new(params)
      results = []
      @builder.paragraphs(src, params) do |head, tail, first_line, last_line|
        # new_graf: \parskip glue unless this is the start of the list
        vlist.append(GlueNode.new(params.par_skip, 'parskip')) unless vlist.head.equal?(vlist.tail)
        lb = LineBreaker.new(params, @patterns, log: log)
        lines = @vbox_lines || [first_line, last_line]
        res = if greedy
                lb.first_fit_break(head, tail, vlist, params.widow_penalty, lines: lines)
              else
                lb.line_break(head, tail, vlist, params.widow_penalty, lines: lines)
              end
        results << [res, lb.stats]
        # normal_paragraph (§1070): these parameters only last one paragraph
        params.looseness = 0
        params.hang_indent = 0
        params.hang_after = 1
        params.par_shape = nil
      end
      [vlist.vpack, log, results]
    end
  end

  # Badness of a packaged line, as TeX's hpack computes it; overfull lines
  # report INF_BAD + 1.
  def self.line_badness(box)
    x = box.width
    stretch = [0, 0, 0, 0]
    shrink = [0, 0, 0, 0]
    p = box.list
    while p
      case p
      when CharNode, LigatureNode then x -= p.font.width(p.char)
      when BoxNode, RuleNode, KernNode then x -= p.width unless p.is_a?(RuleNode) && p.height == NULL_FLAG
      when GlueNode
        x -= p.spec.width
        stretch[p.spec.stretch_order] += p.spec.stretch
        shrink[p.spec.shrink_order] += p.spec.shrink
      end
      p = p.link
    end
    if x >= 0
      return 0 if stretch[1..].any?(&:positive?)

      Arith.badness(x, stretch[0])
    else
      return 0 if shrink[1..].any?(&:positive?)
      return INF_BAD + 1 if -x > shrink[0]

      Arith.badness(-x, shrink[0])
    end
  end
end
