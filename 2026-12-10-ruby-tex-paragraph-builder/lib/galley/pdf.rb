# frozen_string_literal: true

require 'zlib'

module Galley
  # A small PDF writer for Galley's boxes: embeds the Computer Modern Type 1
  # fonts (from .pfb files), positions every glyph where TeX's hlist_out
  # would put it, and can draw rules and colored annotations.
  class PDF
    PT = 72.0 / 72.27 # one TeX point in PDF units (big points)

    attr_accessor :rule_rgb
    # optional lambda(box) -> [r, g, b] or nil: shade the interword spaces
    attr_accessor :space_shader

    def initialize(page_width:, page_height:, pfb_dir: nil)
      @rule_rgb = [0, 0, 0]
      @w = page_width
      @h = page_height
      @pfb_dir = pfb_dir
      @pages = []
      @fonts = {} # TFM -> resource name
      @cur = nil
    end

    def new_page
      @cur = +''
      @pages << @cur
    end

    # sp -> PDF units
    def u(sp) = sp / 65_536.0 * PT

    # Draw a box with its reference point at (x, y) in PDF coordinates
    # (y measured upward from the bottom of the page).
    def box(b, x, y)
      b.is_a?(HListNode) ? hlist(b, x, y) : vlist(b, x, y)
    end

    def rect(x, y, w, h, rgb)
      @cur << format("%.3f %.3f %.3f rg %.3f %.3f %.3f %.3f re f 0 g\n", *rgb, x, y, w, h)
    end

    def text(str, font, x, y, rgb = [0, 0, 0])
      name = font_name(font)
      size = u(font.size)
      @cur << format("%.3f %.3f %.3f rg BT /%s %.4f Tf 1 0 0 1 %.4f %.4f Tm (%s) Tj ET 0 g\n",
                     *rgb, name, size, x, y, escape(str.bytes))
    end

    def width_of(str, font) = u(str.bytes.sum { |c| font.exists?(c) ? font.width(c) : 0 })

    # hlist_out (§619-625): positions are kept in scaled points, and glue
    # uses TeX's cumulative rounding so the stretch never drifts.
    def hlist(b, x, y)
      sign = b.glue_sign
      order = b.glue_order
      g = b.glue_set
      cur_glue = 0.0
      cur_g = 0
      run = []
      run_font = nil
      flush = lambda do
        unless run.empty?
          emit_run(run_font, run, y)
          run = []
        end
      end
      p = b.list
      h = 0 # sp from the left edge of the box
      while p
        case p
        when CharNode, LigatureNode
          if !p.font.equal?(run_font) || run.empty?
            flush.()
            run_font = p.font
          end
          run << [p.char, x + u(h)]
          h += p.font.width(p.char)
        when KernNode
          h += p.width
        when GlueNode
          flush.()
          s = p.spec
          rule_wd = s.width - cur_g
          if sign == STRETCHING && s.stretch_order == order
            cur_glue += s.stretch
            cur_g = vet_round(g * cur_glue)
          elsif sign == SHRINKING && s.shrink_order == order
            cur_glue -= s.shrink
            cur_g = vet_round(g * cur_glue)
          end
          if @space_shader && p.param.nil? && (rgb = @space_shader.(b))
            rect(x + u(h), y - u(b.depth) - 0.5, u(rule_wd + cur_g), u(b.height + b.depth) + 1, rgb)
          end
          h += rule_wd + cur_g
        when HListNode, VListNode
          flush.()
          box(p, x + u(h), y - u(p.shift))
          h += p.width
        when RuleNode
          flush.()
          rh = p.height == NULL_FLAG ? b.height : p.height
          rd = p.depth == NULL_FLAG ? b.depth : p.depth
          rect(x + u(h), y - u(rd), u(p.width), u(rh + rd), @rule_rgb)
          h += p.width
        end
        p = p.link
      end
      flush.()
    end

    def vet_round(v)
      v = 1_000_000_000.0 if v > 1_000_000_000.0
      v = -1_000_000_000.0 if v < -1_000_000_000.0
      v.round
    end

    def vlist(b, x, y)
      cy = y + u(b.height)
      p = b.list
      while p
        case p
        when BoxNode
          cy -= u(p.height)
          box(p, x + u(p.shift), cy)
          cy -= u(p.depth)
        when GlueNode then cy -= u(p.spec.width)
        when KernNode then cy -= u(p.width)
        end
        p = p.link
      end
    end

    def render
      objs = []
      add = ->(s) { objs << s; objs.size }
      catalog = add.(nil)
      pages_id = add.(nil)
      font_ids = {}
      @fonts.each do |font, name|
        font_ids[name] = embed_font(font, add)
      end
      font_res = font_ids.map { |n, id| "/#{n} #{id} 0 R" }.join(' ')
      kids = @pages.map do |content|
        data = Zlib::Deflate.deflate(content, 9)
        cid = add.("<< /Length #{data.bytesize} /Filter /FlateDecode >>\nstream\n#{data}\nendstream")
        add.("<< /Type /Page /Parent #{pages_id} 0 R /MediaBox [0 0 #{fmt(@w)} #{fmt(@h)}] " \
             "/Resources << /Font << #{font_res} >> >> /Contents #{cid} 0 R >>")
      end
      objs[catalog - 1] = "<< /Type /Catalog /Pages #{pages_id} 0 R >>"
      objs[pages_id - 1] = "<< /Type /Pages /Kids [#{kids.map { |k| "#{k} 0 R" }.join(' ')}] /Count #{kids.size} >>"
      out = "%PDF-1.4\n%\xE2\xE3\xCF\xD3\n".b
      offsets = []
      objs.each_with_index do |o, i|
        offsets << out.bytesize
        out << "#{i + 1} 0 obj\n".b << o.b << "\nendobj\n".b
      end
      xref = out.bytesize
      out << "xref\n0 #{objs.size + 1}\n0000000000 65535 f \n"
      offsets.each { |o| out << format("%010d 00000 n \n", o) }
      out << "trailer\n<< /Size #{objs.size + 1} /Root #{catalog} 0 R >>\nstartxref\n#{xref}\n%%EOF\n"
      out
    end

    private

    def fmt(v) = format('%.3f', v).sub(/\.?0+\z/, '')

    def font_name(font)
      @fonts[font] ||= "F#{@fonts.size + 1}"
    end

    def escape(bytes)
      bytes.map do |c|
        if c == 40 || c == 41 || c == 92 then "\\#{c.chr}"
        elsif c < 32 || c > 126 then format('\\%03o', c)
        else c.chr
        end
      end.join
    end

    # One run of glyphs in one font: a single Tm and a TJ array whose numeric
    # adjustments make every glyph land exactly where TeX put it.
    def emit_run(font, run, y)
      x0 = run[0][1]
      name = font_name(font)
      size = u(font.size)
      @cur << format("BT /%s %.4f Tf 1 0 0 1 %.4f %.4f Tm [", name, size, x0, y)
      pen = x0
      run.each do |c, cx|
        adj = (cx - pen) / size * 1000.0
        @cur << format('%.3f', -adj) if adj.abs > 0.0005
        @cur << "(#{escape([c])})"
        pen = cx + pdf_width(font, c) * size / 1000.0
      end
      @cur << "] TJ ET\n"
    end

    def pdf_width(font, c) = (font.width(c) * 1000.0 / font.size).round(3)

    def embed_font(font, add)
      pfb_path = Galley.find("#{font.name}.pfb", *[@pfb_dir, "#{TEXMF}/fonts/type1/public/amsfonts/cm"].compact)
      segs = parse_pfb(File.binread(pfb_path))
      clear, binary, trailer = segs
      data = clear + binary + trailer
      ffile = add.("<< /Length #{data.bytesize} /Length1 #{clear.bytesize} /Length2 #{binary.bytesize} " \
                   "/Length3 #{trailer.bytesize} >>\nstream\n#{data}\nendstream")
      base = clear[/\/FontName\s*\/(\S+)/, 1]
      bbox = clear[/\/FontBBox\s*\{([^\}]*)\}/, 1]&.split&.map(&:to_i) || [0, -250, 1000, 750]
      angle = clear[/\/ItalicAngle\s+(-?[\d.]+)/, 1] || '0'
      desc = add.("<< /Type /FontDescriptor /FontName /#{base} /Flags 4 /FontBBox [#{bbox.join(' ')}] " \
                  "/ItalicAngle #{angle} /Ascent #{bbox[3]} /Descent #{bbox[1]} /CapHeight #{bbox[3]} " \
                  "/StemV 50 /FontFile #{ffile} 0 R >>")
      widths = (0..127).map { |c| font.exists?(c) ? fmt(pdf_width(font, c)) : '0' }
      add.("<< /Type /Font /Subtype /Type1 /BaseFont /#{base} /FirstChar 0 /LastChar 127 " \
           "/Widths [#{widths.join(' ')}] /FontDescriptor #{desc} 0 R >>")
    end

    # .pfb: segments of [0x80, type, len32le, data...]
    def parse_pfb(bin)
      parts = [+''.b, +''.b, +''.b]
      i = 0
      idx = 0
      while i < bin.bytesize && bin.getbyte(i) == 0x80
        type = bin.getbyte(i + 1)
        break if type == 3

        len = bin.byteslice(i + 2, 4).unpack1('V')
        chunk = bin.byteslice(i + 6, len)
        idx = 1 if type == 2
        idx = 2 if type == 1 && idx >= 1
        parts[idx] << chunk
        i += 6 + len
      end
      parts
    end
  end
end
