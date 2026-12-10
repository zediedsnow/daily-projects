# frozen_string_literal: true

module Galley
  # A TeX font metric (.tfm) file, loaded exactly the way TeX's
  # read_font_info (tex.web §560-576) does it: every fix_word is scaled to
  # scaled points with the same integer arithmetic, so widths, kerns and
  # font parameters come out bit-identical to what TeX itself uses.
  class TFM
    NON_CHAR = 256
    NON_ADDRESS = nil
    STOP_FLAG = 128
    KERN_FLAG = 128

    # One lig/kern instruction: skip_byte, next_char, op_byte, rem_byte.
    LigKern = Struct.new(:skip, :next_char, :op, :rem)

    attr_reader :name, :id, :bc, :ec, :size, :design_size, :params,
                :bchar, :false_bchar, :bchar_label, :lig_kern, :kerns
    attr_accessor :hyphen_char, :glue

    def initialize(path, id:, at: nil)
      @name = File.basename(path, '.tfm')
      @id = id # the control sequence TeX prints for this font, e.g. "tenrm"
      data = File.binread(path).bytes
      halves = (0...12).map { |i| (data[2 * i] << 8) | data[2 * i + 1] }
      lf, lh, @bc, @ec, nw, nh, nd, ni, nl, nk, ne, np = halves
      raise "#{path}: bad TFM header" if lf * 4 > data.size || @bc > @ec + 1 || @ec > 255

      words = ->(w) { data[4 * w, 4] }
      base = 6 + lh # first char_info word
      @design_size = fix_header(words.(7))
      z = at || @design_size
      @size = z
      @char_info = (@bc..@ec).map { |c| words.(base + c - @bc) }
      wb = base + (@ec - @bc + 1)
      hb = wb + nw
      db = hb + nh
      ib = db + nd
      lb = ib + ni
      kb = lb + nl
      eb = kb + nk
      pb = eb + ne

      alpha, beta, zp = scale_factors(z)
      sc = ->(w) { store_scaled(words.(w), zp, alpha, beta) }
      @widths = (0...nw).map { |k| sc.(wb + k) }
      @heights = (0...nh).map { |k| sc.(hb + k) }
      @depths = (0...nd).map { |k| sc.(db + k) }
      @italics = (0...ni).map { |k| sc.(ib + k) }
      @lig_kern = (0...nl).map { |k| LigKern.new(*words.(lb + k)) }
      @kerns = (0...nk).map { |k| sc.(kb + k) }

      # font parameters: slant is a pure number, the rest are scaled
      @params = Array.new([np, 7].max + 1, 0)
      (1..np).each do |k|
        b = words.(pb + k - 1)
        if k == 1
          sw = b[0] > 127 ? b[0] - 256 : b[0]
          sw = sw * 256 + b[1]
          sw = sw * 256 + b[2]
          @params[1] = sw * 16 + b[3] / 16
        else
          @params[k] = store_scaled(b, zp, alpha, beta)
        end
      end

      # boundary character handling (§573, §576)
      bch_label = 0o77777
      @bchar = 256
      unless @lig_kern.empty?
        first = @lig_kern[0]
        @bchar = first.next_char if first.skip == 255
        last = @lig_kern[-1]
        bch_label = 256 * last.op + last.rem if last.skip == 255
      end
      @bchar_label = bch_label < nl ? bch_label : NON_ADDRESS
      @false_bchar = @bchar
      @false_bchar = NON_CHAR if @bchar <= @ec && @bchar >= @bc && exists?(@bchar)
      @hyphen_char = 45 # plain TeX's \defaulthyphenchar=`\-
      @glue = nil
    end

    def exists?(c)
      c >= @bc && c <= @ec && @char_info[c - @bc][0] > 0
    end

    def info(c) = @char_info[c - @bc]
    def width(c) = @widths[info(c)[0]]
    def height(c) = @heights[info(c)[1] >> 4]
    def depth(c) = @depths[info(c)[1] & 15]
    def italic(c) = @italics[info(c)[2] >> 2]
    def tag(c) = info(c)[2] & 3
    def lig_tag?(c) = tag(c) == 1

    # index of the first lig/kern instruction for character c (handles the
    # "restart" indirection for programs longer than 256 entries)
    def lig_kern_start(c)
      k = info(c)[3]
      q = @lig_kern[k]
      k = 256 * q.op + q.rem if q.skip > STOP_FLAG
      k
    end

    def char_kern(q) = @kerns[256 * (q.op - 128) + q.rem]

    def space = @params[2]
    def space_stretch = @params[3]
    def space_shrink = @params[4]
    def x_height = @params[5]
    def quad = @params[6]
    def extra_space = @params[7]

    private

    def fix_header(b)
      z = (b[0] << 8) | b[1]
      z = z * 256 + b[2]
      (z * 16) + (b[3] >> 4)
    end

    def scale_factors(z)
      alpha = 16
      while z >= 0o40000000
        z /= 2
        alpha += alpha
      end
      beta = 256 / alpha
      [alpha * z, beta, z]
    end

    def store_scaled(bytes, z, alpha, beta)
      a, b, c, d = bytes
      sw = ((((d * z) / 256) + (c * z)) / 256 + (b * z)) / beta
      case a
      when 0 then sw
      when 255 then sw - alpha
      else raise 'bad fix_word in TFM'
      end
    end
  end
end
