# frozen_string_literal: true

# Typeset the same paragraphs with pdfTeX and with Galley's PDF writer,
# rasterise both at 300 dpi with pdftoppm and compare pixel by pixel
# (a pixel "differs" when its gray level is off by more than 64/255).
#
#   ruby test/pdftex_pixels.rb

require 'tmpdir'
require_relative '../lib/galley'

def pgm(path)
  data = File.binread(path)
  m = /\AP5\s+(\d+)\s+(\d+)\s+(\d+)\s/.match(data)
  [m[1].to_i, m[2].to_i, data.byteslice(m[0].bytesize..).bytes]
end

ts = Galley::Typesetter.new
root = File.expand_path('..', __dir__)
cases = [
  ['frog-king.tex', '200pt', {}],
  ['frog-king.tex', '150pt', { right_skip: '0pt plus 40pt' }],
  ['darwin.tex', '300pt', {}],
  ['darwin.tex', '120pt', { tolerance: '1000' }],
  ['darwin.tex', '250pt', { looseness: '1' }]
]
total_bad = 0
cases.each do |file, hsize, extra|
  text = File.read(File.join(root, 'examples', file)).gsub(/^%.*\n/, '').strip
  Dir.mktmpdir do |dir|
    params = Galley::Params.new(hsize: hsize)
    extra.each { |k, v| params.set(k, v) }
    box, = ts.vbox(text, params)
    pt = Galley::PDF::PT
    w = (box.width / 65_536.0 * pt + 144).ceil
    h = ((box.height + box.depth) / 65_536.0 * pt + 144).ceil
    pdf = Galley::PDF.new(page_width: w, page_height: h)
    pdf.new_page
    pdf.box(box, 72, h - 72 - box.height / 65_536.0 * pt)
    File.binwrite(File.join(dir, 'galley.pdf'), pdf.render)

    sets = extra.map do |k, v|
      name = { right_skip: 'rightskip', tolerance: 'tolerance', looseness: 'looseness' }.fetch(k)
      "\\#{name}=#{v}\\relax"
    end.join(' ')
    File.write(File.join(dir, 'ref.tex'), <<~TEX)
      \\pdfpagewidth=#{w}bp \\pdfpageheight=#{h}bp \\pdfhorigin=72bp \\pdfvorigin=72bp
      \\shipout\\vbox{\\hsize=#{hsize} #{sets} #{text}\\par}
      \\end
    TEX
    system('pdftex', '-interaction=batchmode', 'ref.tex', chdir: dir, out: File::NULL)
    %w[galley ref].each do |n|
      system('pdftoppm', '-r', '300', '-gray', "#{n}.pdf", n, chdir: dir)
    end
    a = pgm(Dir[File.join(dir, 'galley-*.pgm')].first)
    b = pgm(Dir[File.join(dir, 'ref-*.pgm')].first)
    raise 'page sizes differ' unless a[0, 2] == b[0, 2]

    ink = a[2].count { |v| v < 128 }
    diff = a[2].zip(b[2]).count { |x, y| (x - y).abs > 64 }
    total_bad += 1 if diff > ink / 10_000 # allow anti-aliasing noise (< 0.01%)
    puts format('%-14s hsize=%-6s %-28s %9d ink pixels, %d differ from pdfTeX',
                file, hsize, extra.map { |k, v| "#{k}=#{v}" }.join(' '), ink, diff)
  end
end
exit(total_bad.zero? ? 0 : 1)
