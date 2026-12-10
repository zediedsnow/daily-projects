# frozen_string_literal: true

# Differential test against the real TeX binary.
#
# Generates random paragraphs (ligature-heavy words, punctuation, quotes,
# dashes, explicit hyphens, \-, font changes, italic corrections, ties) with
# random paragraph parameters, typesets each one with `tex` (plain format)
# and with Galley, and compares
#   * the complete \tracingparagraphs=1 trace (every feasible break, its
#     badness, penalty and demerits, every active node created),
#   * every Overfull/Underfull/Tight/Loose \hbox report,
#   * the full \showbox dump of the resulting \vbox (every node, kern,
#     ligature, discretionary, glue setting, penalty and baselineskip),
# byte for byte.
#
#   ruby test/tex_diff.rb [cases=500] [seed=1] [batch=250]

require 'tmpdir'
require_relative '../lib/galley'

N = (ARGV[0] || 500).to_i
SEED = (ARGV[1] || 1).to_i
BATCH = (ARGV[2] || 250).to_i

WORDS = %w[
  the of and to in is that for it as was with be by on not he this are or his from
  at which but have an they you were her she there would their we him been has when
  who will more no if out so said what up its about into than them can only other new
  some could time these two may then do first any my now such like our over man me
  even most made after also did many before must through back years where much your
  way well down should because each just those people how too little state good very
  make world still own see men work long get here between both life being under never
  day same another know while last might us great old year off come since against go
  came right used take three office official officials affluent effluent baffling
  difficult difficulty figure figures fluffy flagrant flag suffix suffixes shuffled
  waffle waffling offer offered offering effect effective efficient sufficient traffic
  afflict affliction fifty fifteen differ different difference shelfful cliff stiff
  coffee toffee buffalo graffiti giraffe scaffold sniffle trifle rifle profile filed
  flight fluid influence inflation reflect reflection conflict flow flower fly fifth
  hyphenation algorithm paragraph typesetting justified demerits badness penalty
  discretionary ligature kerning boundary character Knuth Plass Liang mathematical
  typography beautiful composition compositor manuscript printing printer publisher
  associate associates associated declination obligatory philanthropic present presents
  project projects reciprocity recognizance reformation retribution table tables
  quantum quintessential quixotic zygote xylophone rhythm syzygy encyclopaedia
  supercalifragilistic antidisestablishmentarianism incomprehensibilities
  Mississippi Massachusetts Philadelphia Amsterdam Tbilisi Georgia Caucasus Europe
  AVA AWAY VAT Tokyo Yvonne Wolf Typography LaTeX TeX AT&T NASA UNESCO
  internationalization characterization institutionalization counterrevolutionaries
  electroencephalograph thermodynamics photosynthesis bioluminescence ventriloquist
].freeze

PUNCT = [',', '.', ';', ':', '!', '?', ')', "'"].freeze

def word(rng)
  w = WORDS.sample(random: rng)
  w = w.capitalize if rng.rand < 0.08
  w = w.upcase if rng.rand < 0.02
  w = w.gsub('&', '') # & is special in TeX
  if w.length > 6 && rng.rand < 0.06
    i = rng.rand(2..(w.length - 3))
    w = "#{w[0, i]}\\-#{w[i..]}"
  end
  w
end

def phrase(rng)
  case rng.rand
  when 0...0.05 then "``#{word(rng)} #{word(rng)}''"
  when 0.05...0.08 then "`#{word(rng)}'"
  when 0.08...0.12 then "#{word(rng)}-#{word(rng)}"
  when 0.12...0.14 then "#{rng.rand(1..2000)}--#{rng.rand(1..2000)}"
  when 0.14...0.18
    f = %w[it bf sl tt it].sample(random: rng)
    ic = f == 'it' && rng.rand < 0.6 ? '\\/' : ''
    "{\\#{f} #{Array.new(rng.rand(1..4)) { word(rng) }.join(' ')}#{ic}}"
  when 0.18...0.2 then "(#{word(rng)})"
  else word(rng)
  end
end

def paragraph(rng)
  return Array.new(rng.rand(2..3)) { one_paragraph(rng) }.join('\\par ') if rng.rand < 0.1

  one_paragraph(rng)
end

def one_paragraph(rng)
  n = rng.rand < 0.15 ? rng.rand(1..8) : rng.rand(8..90)
  out = +''
  n.times do |i|
    out << phrase(rng)
    out << PUNCT.sample(random: rng) if rng.rand < 0.12
    if i < n - 1
      sep = rng.rand
      out << (sep < 0.04 ? ' --- ' : sep < 0.08 ? '~' : ' ')
    end
  end
  out << '.' if rng.rand < 0.8
  out
end

def pick(rng, *choices) = choices.sample(random: rng)

def dimen(rng, lo, hi) = format('%.2fpt', lo + rng.rand * (hi - lo)).sub(/\.?0+pt\z/, 'pt')

def random_params(rng)
  p = {}
  p[:hsize] = dimen(rng, 50, 420)
  p[:pretolerance] = pick(rng, 100, 100, -1, 0, 200, 1000, 10_000)
  p[:tolerance] = pick(rng, 200, 200, 100, 500, 1000, 3000, 9999, 10_000)
  p[:looseness] = pick(rng, 0, 0, 0, 0, 1, -1, 2, -2) if rng.rand < 0.3
  p[:emergency_stretch] = dimen(rng, 0, 40) if rng.rand < 0.25
  p[:hyphen_penalty] = pick(rng, 50, 0, 10, 100, 500, 1000, 10_000, -50) if rng.rand < 0.3
  p[:ex_hyphen_penalty] = pick(rng, 50, 0, 1000, 10_000) if rng.rand < 0.2
  p[:line_penalty] = pick(rng, 10, 0, 100, 1000) if rng.rand < 0.2
  p[:adj_demerits] = pick(rng, 10_000, 0, 500, 100_000) if rng.rand < 0.2
  p[:double_hyphen_demerits] = pick(rng, 10_000, 0, 100_000) if rng.rand < 0.2
  p[:final_hyphen_demerits] = pick(rng, 5000, 0, 100_000) if rng.rand < 0.2
  p[:left_hyphen_min] = pick(rng, 1, 2, 3, 4) if rng.rand < 0.2
  p[:right_hyphen_min] = pick(rng, 1, 2, 3, 4) if rng.rand < 0.2
  p[:uc_hyph] = 0 if rng.rand < 0.15
  p[:par_indent] = pick(rng, '0pt', '10pt', '15pt', '1em') if rng.rand < 0.2
  p[:par_indent] = '10pt' if p[:par_indent] == '1em'
  p[:hbadness] = pick(rng, 1000, 0, 100, 10_000, 50) if rng.rand < 0.3
  p[:hfuzz] = pick(rng, '0.1pt', '0pt', '5pt', '16383pt') if rng.rand < 0.2
  p[:club_penalty] = pick(rng, 150, 0, 10_000) if rng.rand < 0.1
  p[:widow_penalty] = pick(rng, 150, 0, 10_000) if rng.rand < 0.1
  p[:broken_penalty] = pick(rng, 100, 0, 500) if rng.rand < 0.1
  if rng.rand < 0.2
    p[:right_skip] = pick(rng, '0pt plus 30pt', '0pt plus 1fil', '0pt plus 2em', '5pt plus 10pt minus 3pt')
    p[:right_skip] = '0pt plus 20pt' if p[:right_skip].include?('em')
  end
  p[:left_skip] = pick(rng, '0pt plus 20pt', '10pt', '3pt plus 1fil') if rng.rand < 0.1
  p[:par_fill_skip] = pick(rng, '0pt plus 1fil', '0pt plus 0.5fil', '30pt plus 1fil', '0pt plus 100pt') if rng.rand < 0.15
  if rng.rand < 0.12
    p[:hang_indent] = dimen(rng, -60, 60)
    p[:hang_after] = rng.rand(-4..4)
  elsif rng.rand < 0.08
    p[:par_shape] = Array.new(rng.rand(1..5)) do
      ind = rng.rand * 40
      [format('%.1fpt', ind), format('%.1fpt', [p[:hsize].to_f - ind - rng.rand * 40, 30].max)]
    end
  end
  p
end

TEX_NAMES = {
  hsize: 'hsize', pretolerance: 'pretolerance', tolerance: 'tolerance', looseness: 'looseness',
  emergency_stretch: 'emergencystretch', hyphen_penalty: 'hyphenpenalty',
  ex_hyphen_penalty: 'exhyphenpenalty', line_penalty: 'linepenalty', adj_demerits: 'adjdemerits',
  double_hyphen_demerits: 'doublehyphendemerits', final_hyphen_demerits: 'finalhyphendemerits',
  left_hyphen_min: 'lefthyphenmin', right_hyphen_min: 'righthyphenmin', uc_hyph: 'uchyph',
  par_indent: 'parindent', hbadness: 'hbadness', hfuzz: 'hfuzz', club_penalty: 'clubpenalty',
  widow_penalty: 'widowpenalty', broken_penalty: 'brokenpenalty', right_skip: 'rightskip',
  left_skip: 'leftskip', par_fill_skip: 'parfillskip', hang_indent: 'hangindent', hang_after: 'hangafter'
}.freeze

def tex_assignments(p)
  p.map do |k, v|
    if k == :par_shape
      "\\parshape #{v.size} #{v.flatten.join(' ')}"
    else
      "\\#{TEX_NAMES.fetch(k)}=#{v}\\relax"
    end
  end.join(' ')
end

def run_tex(cases, dir)
  lines = ['\\tracingparagraphs=1 \\tracingonline=0 \\showboxdepth=10000 \\showboxbreadth=100000']
  starts = []
  cases.each_with_index do |(params, text), i|
    lines << "\\immediate\\write-1{<<<CASE #{i}>>>}"
    starts << lines.size + 1 # 1-based line number of the \setbox line
    lines << "\\setbox0=\\vbox{#{tex_assignments(params)} #{text}\\par}"
    lines << '\\showbox0'
  end
  lines << '\\end'
  File.write(File.join(dir, 't.tex'), lines.join("\n") + "\n")
  system('tex', '-interaction=batchmode', 't.tex', chdir: dir, out: File::NULL, err: File::NULL)
  log = File.read(File.join(dir, 't.log'), encoding: 'binary')
  chunks = {}
  log.split(/^<<<CASE (\d+)>>>\n/).drop(1).each_slice(2) do |idx, body|
    chunks[idx.to_i] = body[/\A.*?(?=^! OK\.$)/m] || body
  end
  [chunks, starts]
end

def run_galley(ts, params, text, line)
  pr = Galley::Params.new(tracing_paragraphs: 1)
  params.each { |k, v| pr.set(k, v) }
  log = Galley::Log.new
  ts.vbox_lines = [line, line]
  box, = ts.vbox(text, pr, log: log)
  log.print_nl('> \\box0=')
  log.show_box(box)
  log.end_diagnostic(true)
  log.to_s
end

if $PROGRAM_NAME == __FILE__
  ts = Galley::Typesetter.new
  rng = Random.new(SEED)
  all = Array.new(N) { [random_params(rng), paragraph(rng)] }
  pass = 0
  fails = []
  stats = Hash.new(0)
  t0 = Time.now
  all.each_slice(BATCH).with_index do |cases, bi|
    Dir.mktmpdir do |dir|
      chunks, starts = run_tex(cases, dir)
      cases.each_with_index do |(params, text), i|
        want = chunks[i] or raise "no TeX output for case #{i}"
        begin
          got = run_galley(ts, params, text, starts[i])
        rescue StandardError => e
          got = "EXCEPTION #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}"
        end
        stats[:passes2] += 1 if want.include?('@secondpass')
        stats[:emergency] += 1 if want.include?('@emergencypass')
        stats[:hyphens] += want.scan(/^\.+\\discretionary/).size
        stats[:feasible] += want.scan(/^@/).size
        stats[:overfull] += 1 if want.include?('Overfull')
        if got.b == want
          pass += 1
        else
          fails << [bi * BATCH + i, params, text, want, got]
        end
      end
    end
  end
  puts "#{pass}/#{N} paragraphs byte-identical to TeX (seed #{SEED}, #{(Time.now - t0).round(1)} s)"
  puts "  coverage: #{stats[:passes2]} needed a second pass, #{stats[:emergency]} an emergency pass, " \
       "#{stats[:overfull]} had overfull lines; #{stats[:feasible]} trace lines (@...) and " \
       "#{stats[:hyphens]} discretionaries compared"
  fails.first(3).each do |idx, params, text, want, got|
    puts "\n--- case #{idx}: #{params.inspect}\n#{text}"
    w = want.lines
    g = got.lines
    k = (0...[w.size, g.size].max).find { |j| w[j] != g[j] }
    puts "first difference at line #{k + 1}:"
    puts "  tex:    #{w[k].inspect}"
    puts "  galley: #{g[k].inspect}"
    File.write("#{Dir.tmpdir}/galley_case_#{idx}_tex.txt", want)
    File.write("#{Dir.tmpdir}/galley_case_#{idx}_galley.txt", got)
  end
  exit(fails.empty? ? 0 : 1)
end
