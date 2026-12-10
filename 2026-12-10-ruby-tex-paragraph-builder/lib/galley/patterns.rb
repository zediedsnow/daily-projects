# frozen_string_literal: true

module Galley
  # Liang's hyphenation patterns plus TeX's exception dictionary, read from a
  # TeX source file containing \patterns{...} and \hyphenation{...}
  # (for example plain TeX's hyphen.tex).
  #
  # Patterns live in a trie keyed by character codes; each node that ends a
  # pattern stores the non-zero inter-letter values as [offset, value]
  # pairs, which is what TeX's packed trie_op lists encode.
  class Patterns
    attr_reader :count, :exceptions

    def initialize
      @trie = {}
      @count = 0
      @exceptions = {}
    end

    def self.load(path)
      pats = new
      src = File.read(path).gsub(/%.*$/, '')
      src.scan(/\\patterns\s*\{([^}]*)\}/m) { |(body)| body.split.each { |p| pats.add_pattern(p) } }
      src.scan(/\\hyphenation\s*\{([^}]*)\}/m) { |(body)| body.split.each { |w| pats.add_exception(w) } }
      pats
    end

    # "a1b2c" -> letters "abc", values [0,1,2,0]; '.' is the word boundary (code 0)
    def add_pattern(pat)
      letters = []
      values = [0]
      pat.each_char do |ch|
        if ch =~ /\d/
          values[-1] = ch.to_i
        else
          letters << (ch == '.' ? 0 : lc(ch.ord))
          values << 0
        end
      end
      node = @trie
      letters.each { |c| node = (node[c] ||= {}) }
      ops = values.each_with_index.filter_map { |v, i| [i, v] if v.positive? }
      raise "duplicate pattern #{pat}" if node.key?(:ops)

      node[:ops] = ops
      @count += 1
    end

    def add_exception(word)
      positions = []
      letters = []
      word.each_char do |ch|
        if ch == '-'
          positions << letters.size
        else
          letters << lc(ch.ord)
        end
      end
      return if letters.size < 2

      @exceptions[letters] = positions
    end

    def lc(c) = (c >= 65 && c <= 90 ? c + 32 : c)

    # Fill hyf[0..hn] for the word hc[1..hn] (TeX §923); hc[0] and hc[hn+1]
    # are boundaries.  Returns the hyf array.
    def hyphenate(hc, hn, l_hyf, r_hyf)
      hyf = Array.new(hn + 2, 0)
      ex = @exceptions[hc[1, hn]]
      if ex
        ex.each { |k| hyf[k] = 1 }
      else
        word = [0, *hc[1, hn], 0]
        (0..(hn - r_hyf + 1)).each do |j|
          node = @trie
          l = j
          while l < word.size && (node = node[word[l]])
            node[:ops]&.each do |i, v|
              pos = j - 1 + i
              hyf[pos] = v if pos >= 0 && v > hyf[pos]
            end
            l += 1
          end
        end
      end
      (0...l_hyf).each { |k| hyf[k] = 0 }
      (0...r_hyf).each { |k| hyf[hn - k] = 0 }
      hyf
    end
  end
end
