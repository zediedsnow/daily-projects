# frozen_string_literal: true

module Galley
  # Turns a small subset of plain TeX into horizontal lists, the way TeX's
  # main_control does (§1030-1044): consecutive characters go through the
  # font's ligature/kern program with lookahead and boundary characters,
  # explicit hyphens get an empty discretionary after them, and spaces
  # become glue scaled by the space factor.
  #
  # Supported input: text, blank line = paragraph, {groups}, \rm \it \bf
  # \sl \tt, \- (discretionary hyphen), \/ (italic correction), ~ (tie),
  # "\ " (control space), \par and % comments.
  class Builder
    Token = Struct.new(:kind, :value, :line)
    NON_CHAR = TFM::NON_CHAR

    attr_reader :fonts

    # plain TeX's fonts and the control sequences that select them
    PLAIN_FONTS = { 'rm' => %w[tenrm cmr10], 'it' => %w[tenit cmti10], 'bf' => %w[tenbf cmbx10],
                    'sl' => %w[tensl cmsl10], 'tt' => %w[tentt cmtt10] }.freeze

    def self.load_plain_fonts(tfm_dir)
      PLAIN_FONTS.transform_values do |(id, name)|
        TFM.new(File.join(tfm_dir, "#{name}.tfm"), id: id)
      end
    end

    def initialize(fonts)
      @fonts = fonts
    end

    # IniTeX + plain.tex space factor codes
    def sf_code(c)
      case c
      when 65..90 then 999
      when 41, 39, 93 then 0 # ) ' ]
      when 46, 63, 33 then 3000 # . ? !
      when 58 then 2000 # :
      when 59 then 1500 # ;
      when 44 then 1250 # ,
      else 1000
      end
    end

    # ---- tokenizer (just enough of TeX's get_next) ----------------------------
    def tokenize(src)
      toks = []
      state = :new_line
      i = 0
      line = 1
      while i < src.length
        ch = src[i]
        case ch
        when '%'
          i += 1 while i < src.length && src[i] != "\n"
          next
        when "\n"
          if state == :new_line
            toks << Token.new(:par, nil, line)
          elsif state == :mid_line
            toks << Token.new(:space, nil, line)
          end
          state = :new_line
          line += 1
        when ' ', "\t"
          if state == :mid_line
            toks << Token.new(:space, nil, line)
            state = :skip_blanks
          end
        when '{'
          toks << Token.new(:bgroup, nil, line)
          state = :mid_line
        when '}'
          toks << Token.new(:egroup, nil, line)
          state = :mid_line
        when '~'
          toks << Token.new(:tie, nil, line)
          state = :mid_line
        when '\\'
          i += 1
          if src[i] =~ /[A-Za-z]/
            name = +''
            while i < src.length && src[i] =~ /[A-Za-z]/
              name << src[i]
              i += 1
            end
            i -= 1
            toks << Token.new(name == 'par' ? :par : :cs, name, line)
            state = :skip_blanks
          else
            c = src[i] || ' '
            c = ' ' if c == "\n"
            toks << Token.new(:cs, c, line)
            state = c == ' ' ? :skip_blanks : :mid_line
          end
        else
          toks << Token.new(:char, ch.ord, line)
          state = :mid_line
        end
        i += 1
      end
      toks << Token.new(:par, nil, line)
      toks
    end

    # ---- main control ----------------------------------------------------------
    # Yields [head, tail, begin_line, end_line] for each paragraph.
    def paragraphs(src, params)
      return enum_for(:paragraphs, src, params) unless block_given?

      toks = tokenize(src)
      @font = @fonts['rm']
      @font_stack = []
      @pos = 0
      @toks = toks
      @hmode = false
      until @pos >= @toks.size
        tok = next_token
        reswitch = tok
        while reswitch
          tok = reswitch
          reswitch = nil
          if !@hmode
            case tok.kind
            when :char, :tie
              new_graf(params, tok.line)
              reswitch = tok
            when :cs
              if [' ', '-', '/'].include?(tok.value)
                new_graf(params, tok.line)
                reswitch = tok
              else
                command(tok)
              end
            when :bgroup, :egroup then command(tok)
            end
          else
            case tok.kind
            when :char then reswitch = main_loop(tok.value)
            when :space
              @space_factor == 1000 ? append_normal_space : app_space
            when :tie
              tail_append(PenaltyNode.new(INF_PENALTY))
              append_normal_space
            when :par
              @hmode = false
              yield @head, @tail, @par_line, tok.line
            when :cs
              case tok.value
              when ' ' then append_normal_space
              when '-' then append_discretionary
              when '/' then append_italic_correction
              else command(tok)
              end
            else command(tok)
            end
          end
        end
      end
    end

    private

    def next_token
      t = @toks[@pos]
      @pos += 1
      t
    end

    def command(tok)
      case tok.kind
      when :bgroup then @font_stack.push(@font)
      when :egroup then @font = @font_stack.pop || @font
      when :cs
        raise ArgumentError, "unsupported control sequence \\#{tok.value} (line #{tok.line})" unless @fonts[tok.value]

        @font = @fonts[tok.value]
      end
    end

    def new_graf(params, line)
      @hmode = true
      @head = Node.new
      @tail = @head
      @space_factor = 1000
      @par_line = line
      return unless params.par_indent

      box = HListNode.new
      box.width = params.par_indent
      tail_append(box)
    end

    def tail_append(node)
      @tail.link = node
      @tail = node
    end

    def font_glue(f)
      f.glue ||= GlueSpec.new(f.space, f.space_stretch, NORMAL, f.space_shrink, NORMAL)
    end

    def append_normal_space
      tail_append(GlueNode.new(font_glue(@font)))
    end

    def app_space
      spec = font_glue(@font).dup_spec
      spec.width += @font.extra_space if @space_factor >= 2000
      spec.stretch = Arith.xn_over_d(spec.stretch, @space_factor, 1000)[0]
      spec.shrink = Arith.xn_over_d(spec.shrink, 1000, @space_factor)[0]
      tail_append(GlueNode.new(spec))
    end

    def append_discretionary
      d = DiscNode.new
      tail_append(d)
      c = @font.hyphen_char
      d.pre_break = CharNode.new(@font, c) if c >= 0 && c < 256 && @font.exists?(c)
    end

    def append_italic_correction
      return if @tail.equal?(@head)

      p = if @tail.char? || @tail.is_a?(LigatureNode) then @tail
          else return
          end
      tail_append(KernNode.new(p.font.italic(p.char), KERN_EXPLICIT))
    end

    def adjust_space_factor(c)
      s = sf_code(c)
      if s == 1000
        @space_factor = 1000
      elsif s < 1000
        @space_factor = s if s.positive?
      elsif @space_factor < 1000
        @space_factor = 1000
      else
        @space_factor = s
      end
    end

    # §1034-1040.  Returns the non-character token that ended the string.
    def main_loop(chr)
      f = @font
      lk = f.lig_kern
      bchar = f.bchar
      false_bchar = f.false_bchar
      lig_stack = nil
      cur_l = cur_r = nil
      cur_q = nil
      main_i = nil # we store the character whose program we read
      main_k = nil
      main_j = nil
      ligature_present = lft_hit = rt_hit = ins_disc = false
      pending = nil
      cur_chr = chr

      adjust_space_factor(cur_chr)
      lig_stack = CharNode.new(f, cur_chr)
      cur_l = cur_chr
      cur_q = @tail
      main_k = f.bchar_label
      if main_k.nil?
        state = :move2
      else
        cur_r = cur_l
        cur_l = NON_CHAR
        state = :lig1
      end

      pack_lig = lambda do |x|
        p = LigatureNode.new(f, cur_l, cur_q.link)
        if lft_hit
          p.subtype = 2
          lft_hit = false
        end
        if x && lig_stack.nil?
          p.subtype += 1
          rt_hit = false
        end
        cur_q.link = p
        @tail = p
        ligature_present = false
      end
      wrapup = lambda do |x|
        if cur_l < NON_CHAR
          ins_disc = true if cur_q.link && @tail.char? && @tail.char == f.hyphen_char
          pack_lig.(x) if ligature_present
          if ins_disc
            ins_disc = false
            tail_append(DiscNode.new)
          end
        end
      end

      loop do
        case state
        when :wrapup
          wrapup.(rt_hit)
          state = :move
        when :move
          return pending if lig_stack.nil?

          cur_q = @tail
          cur_l = lig_stack.char
          state = :move1
        when :move1
          state = lig_stack.char? ? :move2 : :move_lig
        when :move2
          unless f.exists?(cur_l)
            warn "Missing character #{cur_l} in font #{f.name}"
            return pending
          end
          main_i = cur_l
          tail_append(lig_stack)
          state = :lookahead
        when :lookahead
          tok = next_token
          if tok&.kind == :char
            cur_chr = tok.value
            adjust_space_factor(cur_chr)
            lig_stack = CharNode.new(f, cur_chr)
            cur_r = cur_chr
            cur_r = NON_CHAR if cur_r == false_bchar
          else
            pending = tok
            cur_r = bchar
            lig_stack = nil
          end
          state = :lig
        when :lig
          # If there's a ligature/kern command relevant to cur_l and cur_r...
          if !(main_i.is_a?(Integer) && f.lig_tag?(main_i)) || cur_r == NON_CHAR
            state = :wrapup
            next
          end
          main_k = f.lig_kern_start(main_i)
          main_j = lk[main_k]
          state = :lig2
        when :lig1
          main_j = lk[main_k]
          state = :lig2
        when :lig2
          if main_j.next_char == cur_r && main_j.skip <= TFM::STOP_FLAG
            # Do ligature or kern command
            if main_j.op >= TFM::KERN_FLAG
              wrapup.(rt_hit)
              tail_append(KernNode.new(f.char_kern(main_j)))
              state = :move
              next
            end
            if cur_l == NON_CHAR
              lft_hit = true
            elsif lig_stack.nil?
              rt_hit = true
            end
            case main_j.op
            when 1, 5
              cur_l = main_j.rem
              main_i = cur_l
              ligature_present = true
            when 2, 6
              cur_r = main_j.rem
              if lig_stack.nil?
                lig_stack = LigItem.new(cur_r)
                bchar = NON_CHAR
              elsif lig_stack.char?
                main_p = lig_stack
                lig_stack = LigItem.new(cur_r)
                lig_stack.lig_ptr = main_p
              else
                lig_stack.char = cur_r
              end
            when 3
              cur_r = main_j.rem
              main_p = lig_stack
              lig_stack = LigItem.new(cur_r)
              lig_stack.link = main_p
            when 7, 11
              wrapup.(false)
              cur_q = @tail
              cur_l = main_j.rem
              main_i = cur_l
              ligature_present = true
            else
              cur_l = main_j.rem
              ligature_present = true
              if lig_stack.nil?
                state = :wrapup
              else
                state = :move1
              end
              next
            end
            if main_j.op > 4 && main_j.op != 7
              state = :wrapup
              next
            end
            if cur_l < NON_CHAR
              state = :lig
            else
              main_k = f.bchar_label
              state = :lig1
            end
            next
          end
          if main_j.skip.zero?
            main_k += 1
          else
            if main_j.skip >= TFM::STOP_FLAG
              state = :wrapup
              next
            end
            main_k += main_j.skip + 1
          end
          state = :lig1
        when :move_lig
          main_p = lig_stack.lig_ptr
          tail_append(main_p) if main_p
          lig_stack = lig_stack.link
          main_i = cur_l
          ligature_present = true
          if lig_stack.nil?
            if main_p
              state = :lookahead
              next
            end
            cur_r = bchar
          else
            cur_r = lig_stack.char
          end
          state = :lig
        end
      end
    end
  end
end
