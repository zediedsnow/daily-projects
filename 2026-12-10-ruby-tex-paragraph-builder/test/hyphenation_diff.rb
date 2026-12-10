# frozen_string_literal: true

# Hyphenate every word of a word list with TeX's \showhyphens and with
# Galley (same plain-TeX settings: hsize=\maxdimen, \pretolerance=-1, so
# every word goes through the hyphenation pass), and compare TeX's printed
# hlist ("[] \tenrm dif-fi-cult") byte for byte.  This exercises the
# pattern trie, the exception dictionary, \lefthyphenmin/\righthyphenmin
# and the reconstitution of ligatures and kerns around each hyphen.
#
#   ruby test/hyphenation_diff.rb [wordlist] [max_words]
#
# The default word list is one word per line; capitalised variants and
# random pseudo-words are mixed in.

require 'tmpdir'
require_relative '../lib/galley'

list = ARGV[0] || %w[/usr/share/dict/words ./words.txt].find { |f| File.exist?(f) }
max = (ARGV[1] || 1_000_000).to_i
rng = Random.new(7)
words = list ? File.readlines(list, chomp: true).grep(/\A[A-Za-z]{2,40}\z/) : []
words = words.first(max)
# random pseudo-words with English letter frequencies and lots of f/i/l
letters = 'eeeeeeeeeeeettttttttaaaaaaaooooooiiiiiinnnnnnsssssshhhhhrrrrrdddllllcccuummwwffffffggyyppbbvkjxqz'
20_000.times { words << Array.new(rng.rand(4..18)) { letters[rng.rand(letters.size)] }.join }
words += words.sample(5000, random: rng).map(&:capitalize)
puts "#{words.size} words#{list ? " from #{list} + pseudo-words" : ' (pseudo-words only)'}"

ts = Galley::Typesetter.new
params = Galley::Params.new(hsize: '16383.99998pt', pretolerance: -1, tolerance: -1, hbadness: 0,
                            par_fill_skip: '0pt')
mismatch = 0
hyphenated = 0
shown = 0
t0 = Time.now
words.each_slice(20_000) do |batch|
  Dir.mktmpdir do |dir|
    File.write(File.join(dir, 'h.tex'), batch.map { |w| "\\showhyphens{#{w}}\n" }.join + "\\end\n")
    system('tex', '-interaction=batchmode', 'h.tex', chdir: dir, out: File::NULL, err: File::NULL)
    tex_lines = File.read(File.join(dir, 'h.log'), encoding: 'binary').scan(/^\[\] \\tenrm .*$/)
    raise "TeX gave #{tex_lines.size} lines for #{batch.size} words" if tex_lines.size != batch.size

    batch.zip(tex_lines).each do |w, want|
      log = Galley::Log.new
      ts.vbox("\\ #{w}", params, log: log)
      got = log.to_s[/^\[\] \\tenrm .*$/]
      hyphenated += 1 if want.include?('-')
      next if got == want

      mismatch += 1
      if shown < 10
        shown += 1
        puts "  #{w}: tex #{want.inspect} galley #{got.inspect}"
      end
    end
  end
end
puts "#{words.size - mismatch}/#{words.size} words hyphenated identically " \
     "(#{hyphenated} with at least one hyphen, #{(Time.now - t0).round(1)} s)"
exit(mismatch.zero? ? 0 : 1)
