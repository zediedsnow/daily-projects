# frozen_string_literal: true

module Galley
  UNITY = 65_536
  INF_BAD = 10_000
  INF_PENALTY = 10_000
  EJECT_PENALTY = -10_000
  AWFUL_BAD = 0o7777777777
  MAX_DIMEN = 0o7777777777
  NULL_FLAG = -0o10000000000 # "running" rule dimension
  IGNORE_DEPTH = -65_536_000

  # glue orders
  NORMAL = 0
  FIL = 1
  FILL = 2
  FILLL = 3

  # glue signs
  STRETCHING = 1
  SHRINKING = 2

  # kern subtypes
  KERN_NORMAL = 0
  KERN_EXPLICIT = 1

  # Glue specification. Values are scaled points (integers).
  class GlueSpec
    attr_accessor :width, :stretch, :stretch_order, :shrink, :shrink_order

    def initialize(width = 0, stretch = 0, stretch_order = NORMAL, shrink = 0, shrink_order = NORMAL)
      @width = width
      @stretch = stretch
      @stretch_order = stretch_order
      @shrink = shrink
      @shrink_order = shrink_order
    end

    def zero?
      @width.zero? && @stretch.zero? && @shrink.zero?
    end

    def dup_spec = GlueSpec.new(@width, @stretch, @stretch_order, @shrink, @shrink_order)
  end

  ZERO_GLUE = GlueSpec.new.freeze

  # Every node carries a `link`, exactly like TeX's mem words, so the
  # algorithms can be ported pointer for pointer.
  class Node
    attr_accessor :link

    def char? = false
  end

  class CharNode < Node
    attr_accessor :font, :char

    def initialize(font, char)
      super()
      @font = font
      @char = char
    end

    def char? = true
    def width = @font.width(@char)
  end

  class LigatureNode < Node
    attr_accessor :font, :char, :lig_ptr, :subtype

    def initialize(font, char, lig_ptr)
      super()
      @font = font
      @char = char
      @lig_ptr = lig_ptr
      @subtype = 0
    end

    def width = @font.width(@char)
  end

  # pseudo-ligature on the ligature stack (never ends up in a list)
  class LigItem < Node
    attr_accessor :char, :lig_ptr

    def initialize(char)
      super()
      @char = char
      @lig_ptr = nil
    end
  end

  class KernNode < Node
    attr_accessor :width, :subtype

    def initialize(width, subtype = KERN_NORMAL)
      super()
      @width = width
      @subtype = subtype
    end
  end

  class GlueNode < Node
    # param: nil for ordinary glue, otherwise the name of the glue
    # parameter it came from (printed as \glue(\name)).
    attr_accessor :spec, :param

    def initialize(spec, param = nil)
      super()
      @spec = spec
      @param = param
    end
  end

  class PenaltyNode < Node
    attr_accessor :penalty

    def initialize(penalty)
      super()
      @penalty = penalty
    end
  end

  class DiscNode < Node
    attr_accessor :pre_break, :post_break, :replace_count

    def initialize
      super()
      @pre_break = nil
      @post_break = nil
      @replace_count = 0
    end
  end

  class RuleNode < Node
    attr_accessor :width, :height, :depth

    def initialize(width = NULL_FLAG, height = NULL_FLAG, depth = NULL_FLAG)
      super()
      @width = width
      @height = height
      @depth = depth
    end
  end

  class BoxNode < Node
    attr_accessor :width, :height, :depth, :shift, :list, :glue_set, :glue_sign, :glue_order

    def initialize
      super()
      @width = @height = @depth = @shift = 0
      @list = nil
      @glue_set = 0.0
      @glue_sign = NORMAL
      @glue_order = NORMAL
    end
  end

  class HListNode < BoxNode; end
  class VListNode < BoxNode; end

  module Arith
    module_function

    # Pascal's div/mod truncate toward zero
    def div(a, b)
      q = a.abs / b.abs
      (a.negative? ^ b.negative?) ? -q : q
    end

    def badness(t, s)
      return 0 if t.zero?
      return INF_BAD if s <= 0

      r = if t <= 7_230_584 then (t * 297) / s
          elsif s >= 1_663_497 then t / (s / 297)
          else t
          end
      r > 1290 ? INF_BAD : (r * r * r + 0o400000) / 0o1000000
    end

    def xn_over_d(x, n, d)
      positive = x >= 0
      x = -x unless positive
      t = (x % 0o100000) * n
      u = (x / 0o100000) * n + (t / 0o100000)
      v = (u % d) * 0o100000 + (t % 0o100000)
      raise 'arithmetic overflow' if u / d >= 0o100000

      u = 0o100000 * (u / d) + (v / d)
      positive ? [u, v % d] : [-u, -(v % d)]
    end

    # TeX's real glue ratio (a C double in TeX Live's build of tex)
    def glue_ratio(num, den) = num.to_f / den

    # scan_dimen for "<decimal><unit>" with the exact rounding of §448-458
    UNITS = { 'pt' => [1, 1], 'in' => [7227, 100], 'pc' => [12, 1], 'cm' => [7227, 254],
              'mm' => [7227, 2540], 'bp' => [7227, 7200], 'dd' => [1238, 1157],
              'cc' => [14_856, 1157], 'sp' => nil }.freeze

    def dimen(str)
      m = /\A\s*([+-]?)(\d*)(?:[.,](\d*))?\s*(pt|in|pc|cm|mm|bp|dd|cc|sp)\s*\z/.match(str.to_s)
      raise ArgumentError, "bad dimension: #{str.inspect}" unless m

      sign = m[1] == '-' ? -1 : 1
      int = m[2].to_i
      digits = (m[3] || '')[0, 17].chars.map(&:to_i)
      return sign * int if m[4] == 'sp'

      f = round_decimals(digits)
      num, den = UNITS.fetch(m[4])
      unless num == 1 && den == 1
        int, rem = xn_over_d(int, num, den)
        f = (num * f + 0o200000 * rem) / den
        int += f / 0o200000
        f %= 0o200000
      end
      raise ArgumentError, 'dimension too large' if int >= 0o40000

      sign * (int * UNITY + f)
    end

    def round_decimals(digits)
      a = 0
      digits.reverse_each { |d| a = (a + d * 0o400000) / 10 }
      (a + 1) / 2
    end

    # print_scaled (§103)
    def scaled(s)
      out = +''
      if s.negative?
        out << '-'
        s = -s
      end
      out << (s / UNITY).to_s << '.'
      s = 10 * (s % UNITY) + 5
      delta = 10
      loop do
        s = s + 0o100000 - 50_000 if delta > UNITY
        out << (48 + s / UNITY).chr
        s = 10 * (s % UNITY)
        delta *= 10
        break if s <= delta
      end
      out
    end
  end
end
