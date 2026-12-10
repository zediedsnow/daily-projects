# frozen_string_literal: true

# Sets the same paragraphs first-fit (as most word processors and browsers
# do) and with TeX's Knuth-Plass algorithm, side by side, shading every
# interword space by how far its line had to stretch or shrink.
# Writes compare.pdf and screenshot.png next to this project's README.
#
#   ruby examples/compare.rb

require_relative '../lib/galley'

root = File.expand_path('..', __dir__)
ts = Galley::Typesetter.new
HSIZE = '200pt'
GAP = 54.0
MARGIN = 54.0

texts = %w[frog-king darwin].map do |n|
  File.read(File.join(root, 'examples', "#{n}.tex")).gsub(/^%.*\n/, '').strip
end

def stats(lines, pen)
  bad = lines.map { |l| Galley.line_badness(l) }
  hyph = lines[0..-2].count { |l| ends_with_hyphen?(l) }
  dem = bad.each_with_index.sum do |b, i|
    next 0 if i == bad.size - 1 && b.zero?

    d = (10 + [b, 10_000].min)
    d = d >= 10_000 ? 100_000_000 : d * d
    d + (ends_with_hyphen?(lines[i]) ? pen * pen : 0)
  end
  { lines: lines.size, worst: bad.max, loose: bad.count { |b| b > 100 }, hyph: hyph, demerits: dem,
    mean: bad[0..-2].sum.to_f / [bad.size - 1, 1].max }
end

def ends_with_hyphen?(line)
  p = line.list
  last = nil
  while p
    last = p if p.is_a?(Galley::CharNode) || p.is_a?(Galley::LigatureNode)
    p = p.link
  end
  last && last.char == 45
end

def shade(box)
  b = Galley.line_badness(box)
  return [1.0, 0.55, 0.55] if b > 100
  return [1.0, 0.84, 0.6] if b > 12

  nil
end

# typeset a ragged-right label with the engine itself
def label(ts, src, width)
  pr = Galley::Params.new(hsize: width, par_indent: '0pt', right_skip: '0pt plus 1fil',
                          par_fill_skip: '0pt')
  box, = ts.vbox(src, pr)
  box
end

params = Galley::Params.new(hsize: HSIZE)
col_w = Galley::Arith.dimen(HSIZE) / 65_536.0 * Galley::PDF::PT
blocks = texts.map do |t|
  greedy, = ts.vbox(t, params, greedy: true)
  _, _, gres = ts.vbox(t, params, greedy: true)
  knuth, = ts.vbox(t, params)
  _, _, kres = ts.vbox(t, params)
  [greedy, knuth, stats(gres[0][0].lines, 50), stats(kres[0][0].lines, 50)]
end

pt = Galley::PDF::PT
page_w = 2 * MARGIN + 2 * col_w + GAP
heights = blocks.map { |g, k, _| [g.height + g.depth, k.height + k.depth].max / 65_536.0 * pt }
page_h = 2 * MARGIN + 60 + heights.sum + blocks.size * 92
pdf = Galley::PDF.new(page_width: page_w, page_height: page_h)
pdf.new_page
put = lambda do |box, x, top|
  pdf.box(box, x, top - box.height / 65_536.0 * pt)
  top - (box.height + box.depth) / 65_536.0 * pt
end
full = "#{(page_w - 2 * MARGIN).floor}pt"
y = page_h - MARGIN
y = put.(label(ts, '{\\bf The same paragraphs, broken two ways}', full), MARGIN, y) - 6
y = put.(label(ts, "{\\it Same fonts, same hyphenation patterns, same justification; only the choice of " \
                   'line breaks differs. Interword spaces are shaded orange when their line is loose or ' \
                   'tight (badness 13--99) and red when it is very loose (badness 100 or more).}', full),
         MARGIN, y) - 18
xs = [MARGIN, MARGIN + col_w + GAP]
blocks.each_with_index do |(greedy, knuth, gs, ks), i|
  tops = ['{\\bf First fit} (greedy, as in most word processors)',
          "{\\bf Knuth--Plass} (TeX's line breaker)"].each_with_index.map do |src, j|
    put.(label(ts, src, HSIZE), xs[j], y)
  end
  y = tops.min - 10
  pdf.space_shader = method(:shade)
  bottoms = [greedy, knuth].each_with_index.map { |box, j| put.(box, xs[j], y) }
  pdf.space_shader = nil
  y = bottoms.min - 8
  ends = [gs, ks].each_with_index.map do |st, j|
    src = format('{\\it %<lines>d lines; mean badness %<mean>.0f; worst %<worst>d; %<hyph>d hyphens; ' \
                 'total demerits %<demerits>d.}', st)
    put.(label(ts, src, HSIZE), xs[j], y)
  end
  y = ends.min - 30
end
out = File.join(root, 'compare.pdf')
File.binwrite(out, pdf.render)
system('pdftoppm', '-r', '150', '-png', '-singlefile', out, File.join(root, 'screenshot'))
puts "wrote compare.pdf and screenshot.png"
blocks.each_with_index do |(_, _, gs, ks), i|
  puts "text #{i + 1}: greedy #{gs.inspect}\n        knuth  #{ks.inspect}"
end
