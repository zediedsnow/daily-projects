# frozen_string_literal: true

module Galley
  # A transcript writer that behaves like TeX's log file: it wraps at
  # max_print_line (79) columns and prints unprintable characters in ^^
  # notation, so our diagnostics can be compared with tex.log byte for byte.
  class Log
    MAX_PRINT_LINE = 79

    attr_reader :offset
    attr_accessor :font_in_short_display, :depth_threshold, :breadth_max

    def initialize
      @out = +''
      @offset = 0
      @font_in_short_display = nil
      @depth_threshold = 100
      @breadth_max = 10_000
      @current_string = +''
    end

    def to_s = @out

    def print_raw_char(ch)
      @out << ch
      @offset += 1
      print_ln if @offset == MAX_PRINT_LINE
    end

    def print(str)
      str.each_char { |ch| print_raw_char(ch) }
    end

    def print_ln
      @out << "\n"
      @offset = 0
    end

    def print_nl(str)
      print_ln if @offset.positive?
      print(str)
    end

    def print_esc(name) = print("\\#{name}")
    def print_int(n) = print(n.to_s)
    def print_scaled(s) = print(Arith.scaled(s))

    # print_ASCII: printable ASCII as is, everything else in ^^ form
    def print_ascii(c)
      if c >= 32 && c < 127
        print_raw_char(c.chr)
      elsif c < 64
        print("^^#{(c + 64).chr}")
      elsif c < 128
        print("^^#{(c - 64).chr}")
      else
        print("^^#{format('%02x', c)}")
      end
    end

    def begin_diagnostic; end

    def end_diagnostic(blank_line)
      print_nl('')
      print_ln if blank_line
    end

    # ---- short_display (§174-175) ------------------------------------------
    def short_display(p)
      while p
        if p.char?
          if p.font != @font_in_short_display
            print_esc(p.font.id)
            print_raw_char(' ')
            @font_in_short_display = p.font
          end
          print_ascii(p.char)
        else
          case p
          when BoxNode then print('[]')
          when RuleNode then print_raw_char('|')
          when GlueNode then print_raw_char(' ') unless p.spec.equal?(ZERO_GLUE)
          when LigatureNode then short_display(p.lig_ptr)
          when DiscNode
            short_display(p.pre_break)
            short_display(p.post_break)
            n = p.replace_count
            while n.positive?
              p = p.link if p.link
              n -= 1
            end
          end
        end
        p = p.link
      end
    end

    # ---- show_box (§180-198) -----------------------------------------------
    def show_box(p)
      show_node_list(p)
      print_ln
    end

    def print_glue(d, order, unit)
      print_scaled(d)
      if order > NORMAL
        print('fil')
        (order - 1).times { print_raw_char('l') }
      elsif unit
        print(unit)
      end
    end

    def print_spec(spec, unit = nil)
      print_scaled(spec.width)
      print(unit) if unit
      unless spec.stretch.zero?
        print(' plus ')
        print_glue(spec.stretch, spec.stretch_order, unit)
      end
      return if spec.shrink.zero?

      print(' minus ')
      print_glue(spec.shrink, spec.shrink_order, unit)
    end

    def print_rule_dimen(d)
      d == NULL_FLAG ? print_raw_char('*') : print_scaled(d)
    end

    def print_font_and_char(font, char)
      print_esc(font.id)
      print_raw_char(' ')
      print_ascii(char)
    end

    def node_list_display(p)
      @current_string << '.'
      show_node_list(p)
      @current_string.chop!
    end

    def show_node_list(p)
      if @current_string.length > @depth_threshold
        print(' []') if p
        return
      end
      n = 0
      while p
        print_ln
        print(@current_string)
        n += 1
        if n > @breadth_max
          print('etc.')
          return
        end
        display_node(p)
        p = p.link
      end
    end

    def display_node(p)
      if p.char?
        print_font_and_char(p.font, p.char)
        return
      end
      case p
      when BoxNode
        print_esc(p.is_a?(HListNode) ? 'h' : 'v')
        print('box(')
        print_scaled(p.height)
        print_raw_char('+')
        print_scaled(p.depth)
        print(')x')
        print_scaled(p.width)
        display_glue_set(p)
        if p.shift != 0
          print(', shifted ')
          print_scaled(p.shift)
        end
        node_list_display(p.list)
      when RuleNode
        print_esc('rule(')
        print_rule_dimen(p.height)
        print_raw_char('+')
        print_rule_dimen(p.depth)
        print(')x')
        print_rule_dimen(p.width)
      when GlueNode
        print_esc('glue')
        if p.param
          print_raw_char('(')
          print_esc(p.param)
          print_raw_char(')')
        end
        print_raw_char(' ')
        print_spec(p.spec)
      when KernNode
        print_esc('kern')
        print_raw_char(' ') if p.subtype != KERN_NORMAL
        print_scaled(p.width)
      when LigatureNode
        print_font_and_char(p.font, p.char)
        print(' (ligature ')
        print_raw_char('|') if p.subtype > 1
        @font_in_short_display = p.font
        short_display(p.lig_ptr)
        print_raw_char('|') if p.subtype.odd?
        print_raw_char(')')
      when PenaltyNode
        print_esc('penalty ')
        print_int(p.penalty)
      when DiscNode
        print_esc('discretionary')
        if p.replace_count.positive?
          print(' replacing ')
          print_int(p.replace_count)
        end
        node_list_display(p.pre_break)
        @current_string << '|'
        show_node_list(p.post_break)
        @current_string.chop!
      else
        print('Unknown node type!')
      end
    end

    def display_glue_set(p)
      g = p.glue_set
      return if g.zero? || p.glue_sign == NORMAL

      print(', glue set ')
      print('- ') if p.glue_sign == SHRINKING
      if g.abs > 20_000.0
        print(g.positive? ? '>' : '< -')
        print_glue(20_000 * UNITY, p.glue_order, nil)
      else
        print_glue((UNITY * g).round, p.glue_order, nil)
      end
    end
  end
end
