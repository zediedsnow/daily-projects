# frozen_string_literal: true

module Galley
  # TeX's paragraph builder: tex.web parts 38-42 (§813-965), ported
  # pointer for pointer.  Knuth-Plass optimal line breaking over an active
  # list with delta nodes, the three passes (pretolerance, tolerance with
  # hyphenation, emergency stretch), looseness, Liang hyphenation and the
  # ligature/kern reconstitution of hyphenated words.
  class LineBreaker
    UNHYPHENATED = 0
    HYPHENATED = 1
    VERY_LOOSE_FIT = 0
    LOOSE_FIT = 1
    DECENT_FIT = 2
    TIGHT_FIT = 3
    MAX_HALFWORD = 0xFFFFFFF
    NON_CHAR = TFM::NON_CHAR

    class ActiveNode < Node
      attr_accessor :type, :fitness, :break_node, :line_number, :total_demerits
    end

    class DeltaNode < Node
      attr_accessor :w

      def initialize(w)
        super()
        @w = w
      end
    end

    class PassiveNode < Node
      attr_accessor :cur_break, :prev_break, :serial
    end

    Result = Struct.new(:lines, :best_line, :passes, :demerits)

    attr_reader :log, :stats

    def initialize(params, patterns, log: nil)
      @p = params
      @patterns = patterns
      @log = log
      @lc = ->(c) { (c >= 97 && c <= 122) ? c : ((c >= 65 && c <= 90) ? c + 32 : 0) }
      @stats = Hash.new(0)
    end

    def tracing? = @log && @p.tracing_paragraphs.positive?

    # Break the hlist starting at head.link.  Appends the lines (with
    # interline penalties) to the given VList builder.  prev_graf is the
    # number of lines already in this paragraph (0 normally).
    def line_break(head, tail, vlist, final_widow_penalty, prev_graf: 0, lines: nil)
      @lines_info = lines
      @temp_head = Node.new
      @temp_head.link = head.link
      # Get ready to start line breaking (§816)
      if tail.char? || !tail.is_a?(GlueNode)
        pen = PenaltyNode.new(INF_PENALTY)
        tail.link = pen
        tail = pen
      else
        # replace the final glue by an infinite penalty
        pen = PenaltyNode.new(INF_PENALTY)
        prev = @temp_head
        prev = prev.link until prev.link.equal?(tail)
        prev.link = pen
        tail = pen
      end
      tail.link = GlueNode.new(@p.par_fill_skip, 'parfillskip')
      @prev_graf = prev_graf
      @l_hyf_init = norm_min(@p.left_hyphen_min)
      @r_hyf_init = norm_min(@p.right_hyphen_min)

      left = finite(@p.left_skip)
      right = finite(@p.right_skip)
      @background = [0, left.width + right.width, 0, 0, 0, 0, left.shrink + right.shrink]
      @background[2 + left.stretch_order] += left.stretch
      @background[2 + right.stretch_order] += right.stretch

      @minimum_demerits = AWFUL_BAD
      @minimal_demerits = [AWFUL_BAD] * 4
      @best_place = [nil] * 4
      @best_pl_line = [0] * 4

      setup_line_lengths
      @active = ActiveNode.new
      @active.type = HYPHENATED
      @active.line_number = MAX_HALFWORD
      @active.fitness = 0

      if @greedy
        first_fit
      else
        find_optimal_breakpoints
      end
      post_line_break(vlist, final_widow_penalty)
    end

    # The same paragraph broken "first fit" (what most word processors and
    # browsers do): hyphenate every word with TeX's own hyphenate, then put
    # as much material on each line as fits (allowing shrink), and justify
    # the result with TeX's post_line_break.  Used for comparisons.
    def first_fit_break(head, tail, vlist, final_widow_penalty, prev_graf: 0, lines: nil)
      @greedy = true
      line_break(head, tail, vlist, final_widow_penalty, prev_graf: prev_graf, lines: lines)
    ensure
      @greedy = false
    end

    private

    def norm_min(h) = h <= 0 ? 1 : (h >= 63 ? 63 : h)

    def finite(spec)
      return spec unless spec.shrink_order != NORMAL && spec.shrink != 0

      s = spec.dup_spec
      s.shrink_order = NORMAL
      s
    end

    def setup_line_lengths
      @par_shape = @p.par_shape
      if @par_shape.nil?
        if @p.hang_indent.zero?
          @last_special_line = 0
          @second_width = @p.hsize
          @second_indent = 0
        else
          @last_special_line = @p.hang_after.abs
          if @p.hang_after.negative?
            @first_width = @p.hsize - @p.hang_indent.abs
            @first_indent = @p.hang_indent >= 0 ? @p.hang_indent : 0
            @second_width = @p.hsize
            @second_indent = 0
          else
            @first_width = @p.hsize
            @first_indent = 0
            @second_width = @p.hsize - @p.hang_indent.abs
            @second_indent = @p.hang_indent >= 0 ? @p.hang_indent : 0
          end
        end
      else
        @last_special_line = @par_shape.size - 1
        @second_indent, @second_width = @par_shape[-1]
      end
      @easy_line = @p.looseness.zero? ? @last_special_line : MAX_HALFWORD
    end

    def width_of(s)
      case s
      when CharNode, LigatureNode then s.font.width(s.char)
      when BoxNode, RuleNode, KernNode then s.width
      else raise 'confusion: disc'
      end
    end

    # ---- §863: Find optimal breakpoints -------------------------------------
    def find_optimal_breakpoints
      @threshold = @p.pretolerance
      if @threshold >= 0
        if tracing?
          @log.begin_diagnostic
          @log.print_nl('@firstpass')
        end
        @second_pass = false
        @final_pass = false
      else
        @threshold = @p.tolerance
        @second_pass = true
        @final_pass = @p.emergency_stretch <= 0
        @log.begin_diagnostic if tracing?
      end
      @passes = 1
      loop do
        @threshold = INF_BAD if @threshold > INF_BAD
        if @second_pass
          @l_hyf = @l_hyf_init
          @r_hyf = @r_hyf_init
        end
        # Create an active breakpoint representing the beginning of the paragraph
        q = ActiveNode.new
        q.type = UNHYPHENATED
        q.fitness = DECENT_FIT
        q.link = @active
        q.break_node = nil
        q.line_number = @prev_graf + 1
        q.total_demerits = 0
        @active.link = q
        @active_width = @background.dup
        @passive = nil
        @printed_node = @temp_head
        @pass_number = 0
        @log.font_in_short_display = nil if @log

        @cur_p = @temp_head.link
        auto_breaking = true
        prev_p = @cur_p
        while @cur_p && !@active.link.equal?(@active)
          if @cur_p.char?
            prev_p = @cur_p
            while @cur_p.char?
              @active_width[1] += @cur_p.font.width(@cur_p.char)
              @cur_p = @cur_p.link
            end
          end
          case @cur_p
          when BoxNode, RuleNode
            @active_width[1] += @cur_p.width
          when GlueNode
            if auto_breaking && (prev_p.char? || precedes_break?(prev_p) ||
                                 (prev_p.is_a?(KernNode) && prev_p.subtype != KERN_EXPLICIT))
              try_break(0, UNHYPHENATED)
            end
            g = @cur_p.spec = finite(@cur_p.spec)
            @active_width[1] += g.width
            @active_width[2 + g.stretch_order] += g.stretch
            @active_width[6] += g.shrink
            try_hyphenate if @second_pass && auto_breaking
          when KernNode
            if @cur_p.subtype == KERN_EXPLICIT
              nxt = @cur_p.link
              try_break(0, UNHYPHENATED) if !nxt.char? && auto_breaking && nxt.is_a?(GlueNode)
            end
            @active_width[1] += @cur_p.width
          when LigatureNode
            @active_width[1] += @cur_p.font.width(@cur_p.char)
          when DiscNode
            s = @cur_p.pre_break
            @disc_width = 0
            if s.nil?
              try_break(@p.ex_hyphen_penalty, HYPHENATED)
            else
              while s
                @disc_width += width_of(s)
                s = s.link
              end
              @active_width[1] += @disc_width
              try_break(@p.hyphen_penalty, HYPHENATED)
              @active_width[1] -= @disc_width
            end
            r = @cur_p.replace_count
            s = @cur_p.link
            while r.positive?
              @active_width[1] += width_of(s)
              r -= 1
              s = s.link
            end
            prev_p = @cur_p
            @cur_p = s
            next
          when PenaltyNode
            try_break(@cur_p.penalty, UNHYPHENATED)
          else
            raise "confusion: paragraph (#{@cur_p.class})"
          end
          prev_p = @cur_p
          @cur_p = @cur_p.link
        end
        if @cur_p.nil?
          # Try the final line break at the end of the paragraph
          try_break(EJECT_PENALTY, HYPHENATED)
          unless @active.link.equal?(@active)
            r = @active.link
            @fewest_demerits = AWFUL_BAD
            loop do
              if !r.is_a?(DeltaNode) && r.total_demerits < @fewest_demerits
                @fewest_demerits = r.total_demerits
                @best_bet = r
              end
              r = r.link
              break if r.equal?(@active)
            end
            @best_line = @best_bet.line_number
            break if @p.looseness.zero?

            find_best_for_looseness
            break if @actual_looseness == @p.looseness || @final_pass
          end
        end
        # Clean up the memory by removing the break nodes (nothing to do)
        @passes += 1
        if !@second_pass
          @log.print_nl('@secondpass') if tracing?
          @threshold = @p.tolerance
          @second_pass = true
          @final_pass = @p.emergency_stretch <= 0
        else
          @log.print_nl('@emergencypass') if tracing?
          @background[2] += @p.emergency_stretch
          @final_pass = true
        end
      end
      @log.end_diagnostic(true) if tracing?
      @stats[:passes] = @passes
    end

    def find_best_for_looseness
      r = @active.link
      @actual_looseness = 0
      loop do
        unless r.is_a?(DeltaNode)
          line_diff = r.line_number - @best_line
          if (line_diff < @actual_looseness && @p.looseness <= line_diff) ||
             (line_diff > @actual_looseness && @p.looseness >= line_diff)
            @best_bet = r
            @actual_looseness = line_diff
            @fewest_demerits = r.total_demerits
          elsif line_diff == @actual_looseness && r.total_demerits < @fewest_demerits
            @best_bet = r
            @fewest_demerits = r.total_demerits
          end
        end
        r = r.link
        break if r.equal?(@active)
      end
      @best_line = @best_bet.line_number
    end

    # math_node and everything after it are discardable
    def precedes_break?(p) = !p.is_a?(GlueNode) && !p.is_a?(KernNode) && !p.is_a?(PenaltyNode)

    # ---- §829: try_break ----------------------------------------------------
    def try_break(pi, break_type)
      if pi.abs >= INF_PENALTY
        if pi.positive?
          update_printed_node
          return
        end
        pi = EJECT_PENALTY
      end
      no_break_yet = true
      prev_r = @active
      prev_prev_r = nil
      old_l = 0
      cur_active_width = @active_width.dup
      break_width = nil
      line_width = 0
      loop do
        r = prev_r.link
        if r.is_a?(DeltaNode)
          (1..6).each { |i| cur_active_width[i] += r.w[i] }
          prev_prev_r = prev_r
          prev_r = r
          next
        end
        # If a line number class has ended, create new active nodes for the
        # best feasible breaks in that class; then return if r=last_active
        l = r.line_number
        if l > old_l
          if @minimum_demerits < AWFUL_BAD && (old_l != @easy_line || r.equal?(@active))
            if no_break_yet
              no_break_yet = false
              break_width = compute_break_width(break_type)
            end
            # Insert a delta node to prepare for breaks at cur_p
            if prev_r.is_a?(DeltaNode)
              (1..6).each { |i| prev_r.w[i] = prev_r.w[i] - cur_active_width[i] + break_width[i] }
            elsif prev_r.equal?(@active)
              @active_width = break_width.dup
            else
              q = DeltaNode.new((0..6).map { |i| i.zero? ? 0 : break_width[i] - cur_active_width[i] })
              q.link = r
              prev_r.link = q
              prev_prev_r = prev_r
              prev_r = q
            end
            adj = @p.adj_demerits.abs
            @minimum_demerits = if adj >= AWFUL_BAD - @minimum_demerits
                                  AWFUL_BAD - 1
                                else
                                  @minimum_demerits + adj
                                end
            (VERY_LOOSE_FIT..TIGHT_FIT).each do |fit_class|
              if @minimal_demerits[fit_class] <= @minimum_demerits
                # Insert a new active node from best_place[fit_class] to cur_p
                pq = PassiveNode.new
                pq.link = @passive
                @passive = pq
                pq.cur_break = @cur_p
                @pass_number += 1
                pq.serial = @pass_number
                pq.prev_break = @best_place[fit_class]
                q = ActiveNode.new
                q.break_node = @passive
                q.line_number = @best_pl_line[fit_class] + 1
                q.fitness = fit_class
                q.type = break_type
                q.total_demerits = @minimal_demerits[fit_class]
                q.link = r
                prev_r.link = q
                prev_r = q
                @stats[:active_nodes] += 1
                print_new_break(q, break_type) if tracing?
              end
              @minimal_demerits[fit_class] = AWFUL_BAD
            end
            @minimum_demerits = AWFUL_BAD
            # Insert a delta node to prepare for the next active node
            unless r.equal?(@active)
              q = DeltaNode.new((0..6).map { |i| i.zero? ? 0 : cur_active_width[i] - break_width[i] })
              q.link = r
              prev_r.link = q
              prev_prev_r = prev_r
              prev_r = q
            end
          end
          if r.equal?(@active)
            update_printed_node
            return
          end
          # Compute the new line width
          if l > @easy_line
            line_width = @second_width
            old_l = MAX_HALFWORD - 1
          else
            old_l = l
            line_width = if l > @last_special_line then @second_width
                         elsif @par_shape.nil? then @first_width
                         else @par_shape[l - 1][1]
                         end
          end
        end

        # Consider the demerits for a line from r to cur_p
        @stats[:lines_considered] += 1
        artificial_demerits = false
        shortfall = line_width - cur_active_width[1]
        if shortfall.positive?
          if cur_active_width[3] != 0 || cur_active_width[4] != 0 || cur_active_width[5] != 0
            b = 0
            fit_class = DECENT_FIT
          elsif shortfall > 7_230_584 && cur_active_width[2] < 1_663_497
            b = INF_BAD
            fit_class = VERY_LOOSE_FIT
          else
            b = Arith.badness(shortfall, cur_active_width[2])
            fit_class = if b > 12
                          b > 99 ? VERY_LOOSE_FIT : LOOSE_FIT
                        else
                          DECENT_FIT
                        end
          end
        else
          b = if -shortfall > cur_active_width[6]
                INF_BAD + 1
              else
                Arith.badness(-shortfall, cur_active_width[6])
              end
          fit_class = b > 12 ? TIGHT_FIT : DECENT_FIT
        end

        deactivate = false
        if b > INF_BAD || pi == EJECT_PENALTY
          if @final_pass && @minimum_demerits == AWFUL_BAD && r.link.equal?(@active) && prev_r.equal?(@active)
            artificial_demerits = true
          elsif b > @threshold
            deactivate = true
          end
          node_r_stays_active = false
        else
          prev_r = r
          next if b > @threshold

          node_r_stays_active = true
        end

        unless deactivate
          # Record a new feasible break
          if artificial_demerits
            d = 0
          else
            d = @p.line_penalty + b
            d = d.abs >= 10_000 ? 100_000_000 : d * d
            if pi != 0
              if pi.positive?
                d += pi * pi
              elsif pi > EJECT_PENALTY
                d -= pi * pi
              end
            end
            if break_type == HYPHENATED && r.type == HYPHENATED
              d += @cur_p ? @p.double_hyphen_demerits : @p.final_hyphen_demerits
            end
            d += @p.adj_demerits if (fit_class - r.fitness).abs > 1
          end
          print_feasible_break(r, b, pi, d, artificial_demerits) if tracing?
          d += r.total_demerits
          if d <= @minimal_demerits[fit_class]
            @minimal_demerits[fit_class] = d
            @best_place[fit_class] = r.break_node
            @best_pl_line[fit_class] = l
            @minimum_demerits = d if d < @minimum_demerits
          end
          next if node_r_stays_active
        end

        # Deactivate node r (§860)
        prev_r.link = r.link
        if prev_r.equal?(@active)
          r = @active.link
          if r.is_a?(DeltaNode)
            (1..6).each { |i| @active_width[i] += r.w[i] }
            cur_active_width = @active_width.dup
            @active.link = r.link
          end
        elsif prev_r.is_a?(DeltaNode)
          r = prev_r.link
          if r.equal?(@active)
            (1..6).each { |i| cur_active_width[i] -= prev_r.w[i] }
            prev_prev_r.link = @active
            prev_r = prev_prev_r
          elsif r.is_a?(DeltaNode)
            (1..6).each { |i| cur_active_width[i] += r.w[i] }
            (1..6).each { |i| prev_r.w[i] += r.w[i] }
            prev_r.link = r.link
          end
        end
      end
    end

    def compute_break_width(break_type)
      bw = @background.dup
      s = @cur_p
      if break_type > UNHYPHENATED && @cur_p
        t = @cur_p.replace_count
        v = @cur_p
        s = @cur_p.post_break
        while t.positive?
          t -= 1
          v = v.link
          bw[1] -= width_of(v)
        end
        while s
          bw[1] += width_of(s)
          s = s.link
        end
        bw[1] += @disc_width
        s = v.link if @cur_p.post_break.nil?
      end
      while s
        break if s.char?

        case s
        when GlueNode
          v = s.spec
          bw[1] -= v.width
          bw[2 + v.stretch_order] -= v.stretch
          bw[6] -= v.shrink
        when PenaltyNode then nil
        when KernNode
          break if s.subtype != KERN_EXPLICIT

          bw[1] -= s.width
        else break
        end
        s = s.link
      end
      bw
    end

    # ---- tracing (§846, §856) --------------------------------------------
    def print_new_break(q, break_type)
      @log.print_nl('@@')
      @log.print_int(@passive.serial)
      @log.print(': line ')
      @log.print_int(q.line_number - 1)
      @log.print_raw_char('.')
      @log.print_int(q.fitness)
      @log.print_raw_char('-') if break_type == HYPHENATED
      @log.print(' t=')
      @log.print_int(q.total_demerits)
      @log.print(' -> @@')
      prev = @passive.prev_break
      prev ? @log.print_int(prev.serial) : @log.print_raw_char('0')
    end

    def print_feasible_break(r, b, pi, d, artificial)
      unless @printed_node.equal?(@cur_p)
        @log.print_nl('')
        if @cur_p.nil?
          @log.short_display(@printed_node.link)
        else
          save_link = @cur_p.link
          @cur_p.link = nil
          @log.print_nl('')
          @log.short_display(@printed_node.link)
          @cur_p.link = save_link
        end
        @printed_node = @cur_p
      end
      @log.print_nl('@')
      if @cur_p.nil?
        @log.print_esc('par')
      elsif !@cur_p.is_a?(GlueNode)
        @log.print_esc(case @cur_p
                       when PenaltyNode then 'penalty'
                       when DiscNode then 'discretionary'
                       when KernNode then 'kern'
                       else 'math'
                       end)
      end
      @log.print(' via @@')
      r.break_node ? @log.print_int(r.break_node.serial) : @log.print_raw_char('0')
      @log.print(' b=')
      b > INF_BAD ? @log.print_raw_char('*') : @log.print_int(b)
      @log.print(' p=')
      @log.print_int(pi)
      @log.print(' d=')
      artificial ? @log.print_raw_char('*') : @log.print_int(d)
    end

    def update_printed_node
      return unless tracing?
      return unless @cur_p && @cur_p.equal?(@printed_node) && @cur_p.is_a?(DiscNode)

      @cur_p.replace_count.times { @printed_node = @printed_node.link }
    end

    def line_width_for(l)
      if l > @last_special_line then @second_width
      elsif @par_shape.nil? then @first_width
      else @par_shape[l - 1][1]
      end
    end

    def first_fit
      @l_hyf = @l_hyf_init
      @r_hyf = @r_hyf_init
      @cur_p = @temp_head.link
      while @cur_p
        try_hyphenate if @cur_p.is_a?(GlueNode)
        @cur_p = @cur_p.link
      end
      breaks = []
      start = @temp_head.link
      start_w = @background[1]
      start_sh = @background[6]
      line = @prev_graf + 1
      loop do
        limit = line_width_for(line)
        best = nil
        chosen = nil
        each_breakpoint(start, start_w, start_sh) do |node, w, sh, pen|
          fits = w - sh <= limit
          if pen <= EJECT_PENALTY
            chosen = fits || best.nil? ? node : best
            break
          end
          if fits
            best = node
          else
            chosen = best || node
            break
          end
        end
        breaks << chosen
        break if chosen.nil?

        line += 1
        start, start_w, start_sh = after_break(chosen)
      end
      prev = nil
      breaks.each do |node|
        pn = PassiveNode.new
        pn.cur_break = node
        pn.prev_break = prev
        prev = pn
      end
      @best_bet = ActiveNode.new
      @best_bet.break_node = prev
      @best_line = @prev_graf + breaks.size + 1
      @fewest_demerits = nil
      @passes = 0
    end

    # yields every legal breakpoint after start with the natural width and
    # shrink of the line that would end there; the paragraph end is nil
    def each_breakpoint(p, w, sh)
      prev = nil
      while p
        case p
        when CharNode, LigatureNode then w += p.font.width(p.char)
        when BoxNode, RuleNode then w += p.width
        when GlueNode
          if prev && (prev.char? || precedes_break?(prev) ||
                      (prev.is_a?(KernNode) && prev.subtype != KERN_EXPLICIT))
            yield p, w, sh, 0
          end
          w += p.spec.width
          sh += p.spec.shrink
        when KernNode
          yield p, w, sh, 0 if p.subtype == KERN_EXPLICIT && p.link.is_a?(GlueNode)
          w += p.width
        when PenaltyNode
          yield p, w, sh, p.penalty if p.penalty < INF_PENALTY
        when DiscNode
          pre = 0
          s = p.pre_break
          while s
            pre += width_of(s)
            s = s.link
          end
          yield p, w + pre, sh, 0
          prev = p
          r = p.replace_count
          p = p.link
          while r.positive?
            w += width_of(p)
            r -= 1
            p = p.link
          end
          next
        end
        prev = p
        p = p.link
      end
      yield nil, w, sh, EJECT_PENALTY
    end

    def after_break(node)
      w = @background[1]
      sh = @background[6]
      if node.is_a?(DiscNode)
        s = node.post_break
        while s
          w += width_of(s)
          s = s.link
        end
        p = node.link
        node.replace_count.times { p = p.link }
        return [p, w, sh] if node.post_break
      else
        p = node.link
      end
      while p && !p.char? && !precedes_break?(p) && !(p.is_a?(KernNode) && p.subtype != KERN_EXPLICIT)
        p = p.link
      end
      [p, w, sh]
    end

    # ---- §877: post_line_break ------------------------------------------------
    def post_line_break(vlist, final_widow_penalty)
      q = @best_bet.break_node
      cur_p = nil
      loop do
        r = q
        q = q.prev_break
        r.prev_break = cur_p # now acts as next_break
        cur_p = r
        break if q.nil?
      end
      cur_line = @prev_graf + 1
      lines = []
      loop do
        # Modify the end of the line to reflect the nature of the break
        q = cur_p.cur_break
        disc_break = false
        post_disc_break = false
        glue_break = false
        if q
          if q.is_a?(GlueNode)
            q.spec = @p.right_skip
            q.param = 'rightskip'
            glue_break = true
          else
            if q.is_a?(DiscNode)
              t = q.replace_count
              if t.zero?
                r = q.link
              else
                r = q
                while t > 1
                  r = r.link
                  t -= 1
                end
                s = r.link
                r = s.link
                s.link = nil
                q.replace_count = 0
              end
              if q.post_break
                s = q.post_break
                s = s.link while s.link
                s.link = r
                r = q.post_break
                q.post_break = nil
                post_disc_break = true
              end
              if q.pre_break
                s = q.pre_break
                q.link = s
                s = s.link while s.link
                q.pre_break = nil
                q = s
              end
              q.link = r
              disc_break = true
            elsif q.is_a?(KernNode)
              q.width = 0
            end
          end
        else
          q = @temp_head
          q = q.link while q.link
        end
        unless glue_break
          r = GlueNode.new(@p.right_skip, 'rightskip')
          r.link = q.link
          q.link = r
          q = r
        end
        # Put the \leftskip glue at the left and detach this line
        r = q.link
        q.link = nil
        q = @temp_head.link
        @temp_head.link = r
        unless @p.left_skip.equal?(ZERO_GLUE)
          r = GlueNode.new(@p.left_skip, 'leftskip')
          r.link = q
          q = r
        end
        # Call the packaging subroutine
        if cur_line > @last_special_line
          cur_width = @second_width
          cur_indent = @second_indent
        elsif @par_shape.nil?
          cur_width = @first_width
          cur_indent = @first_indent
        else
          cur_indent, cur_width = @par_shape[cur_line - 1]
        end
        box = Pack.hpack(q, cur_width, @p, log: @log, lines: @lines_info)
        box.shift = cur_indent
        vlist.append_box(box)
        lines << box
        # Append a penalty node, if a nonzero penalty is appropriate
        if cur_line + 1 != @best_line
          pen = @p.inter_line_penalty
          pen += @p.club_penalty if cur_line == @prev_graf + 1
          pen += final_widow_penalty if cur_line + 2 == @best_line
          pen += @p.broken_penalty if disc_break
          vlist.append(PenaltyNode.new(pen)) if pen != 0
        end
        cur_line += 1
        cur_p = cur_p.prev_break
        if cur_p && !post_disc_break
          # Prune unwanted nodes at the beginning of the next line
          r = @temp_head
          loop do
            q = r.link
            break if q.equal?(cur_p.cur_break)
            break if q.char?
            break if precedes_break?(q)
            break if q.is_a?(KernNode) && q.subtype != KERN_EXPLICIT

            r = q
          end
          @temp_head.link = q unless r.equal?(@temp_head)
        end
        break if cur_p.nil?
      end
      raise 'confusion: line breaking' if cur_line != @best_line || @temp_head.link

      Result.new(lines, @best_line, @passes, @fewest_demerits)
    end

    # ---- §894-903: Try to hyphenate the following word --------------------------
    def try_hyphenate
      prev_s = @cur_p
      s = prev_s.link
      return if s.nil?

      # Skip to node ha
      loop do
        c = nil
        if s.char?
          c = s.char
          @hf = s.font
        elsif s.is_a?(LigatureNode)
          if s.lig_ptr
            q = s.lig_ptr
            c = q.char
            @hf = q.font
          end
        elsif s.is_a?(KernNode) && s.subtype == KERN_NORMAL
          # continue
        else
          return
        end
        if c && @lc.(c) != 0
          return unless @lc.(c) == c || @p.uc_hyph.positive?

          break
        end
        prev_s = s
        s = prev_s.link
      end
      @hyf_char = @hf.hyphen_char
      return if @hyf_char.negative? || @hyf_char > 255

      @ha = prev_s
      return if @l_hyf + @r_hyf > 63

      # Skip to node hb, putting letters into hu and hc
      @hu = Array.new(66, 0)
      @hc = Array.new(66, 0)
      @hn = 0
      catch(:done3) do
        loop do
          if s.char?
            throw :done3 unless s.font.equal?(@hf)
            @hyf_bchar = s.char
            c = s.char
            throw :done3 if @lc.(c).zero?
            throw :done3 if @hn == 63
            @hb = s
            @hn += 1
            @hu[@hn] = c
            @hc[@hn] = @lc.(c)
            @hyf_bchar = NON_CHAR
          elsif s.is_a?(LigatureNode)
            throw :done3 unless s.font.equal?(@hf)
            j = @hn
            q = s.lig_ptr
            @hyf_bchar = q.char if q
            while q
              c = q.char
              throw :done3 if @lc.(c).zero?
              throw :done3 if j == 63
              j += 1
              @hu[j] = c
              @hc[j] = @lc.(c)
              q = q.link
            end
            @hb = s
            @hn = j
            @hyf_bchar = s.subtype.odd? ? @hf.bchar : NON_CHAR
          elsif s.is_a?(KernNode) && s.subtype == KERN_NORMAL
            @hb = s
            @hyf_bchar = @hf.bchar
          else
            throw :done3
          end
          s = s.link
        end
      end
      # Check that the nodes following hb permit hyphenation
      return if @hn < @l_hyf + @r_hyf

      loop do
        unless s.char?
          case s
          when LigatureNode then nil
          when KernNode then break if s.subtype != KERN_NORMAL
          when GlueNode, PenaltyNode then break
          else return
          end
        end
        s = s.link
      end
      hyphenate
    end

    # ---- §895: hyphenate ----------------------------------------------------
    def hyphenate
      @stats[:words_tried] += 1
      @hyf = @patterns.hyphenate(@hc, @hn, @l_hyf, @r_hyf)
      @hyf.fill(0, @hyf.size...68)
      return unless (@l_hyf..(@hn - @r_hyf)).any? { |j| @hyf[j].odd? }

      @stats[:words_hyphenated] += 1
      hf = @hf
      # Replace nodes ha..hb by a sequence of nodes that includes the
      # discretionary hyphens (§903)
      q = @hb.link
      @hb.link = nil
      r = @ha.link
      @ha.link = nil
      bchar = @hyf_bchar
      found2 = false
      common = false
      ha = @ha
      if ha.char?
        if !ha.font.equal?(hf)
          found2 = true
        else
          @init_list = ha
          @init_lig = false
          @hu[0] = ha.char
        end
      elsif ha.is_a?(LigatureNode)
        if !ha.font.equal?(hf)
          found2 = true
        else
          @init_list = ha.lig_ptr
          @init_lig = true
          @init_lft = ha.subtype > 1
          @hu[0] = ha.char
          if @init_list.nil? && @init_lft
            @hu[0] = 256
            @init_lig = false
          end
        end
      else
        if !r.char? && r.is_a?(LigatureNode) && r.subtype > 1
          found2 = true
        else
          j = 1
          s = ha
          @init_list = nil
          common = true
        end
      end
      if found2
        s = ha
        j = 0
        @hu[0] = 256
        @init_lig = false
        @init_list = nil
      elsif !common
        s = @cur_p
        s = s.link until s.link.equal?(ha)
        j = 0
      end

      # Reconstitute nodes for the hyphenated word, inserting discretionary hyphens
      @hold_head = Node.new
      loop do
        l = j
        j = reconstitute(j, @hn, bchar, @hyf_char) + 1
        if @hyphen_passed.zero?
          s.link = @hold_head.link
          s = s.link while s.link
          if @hyf[j - 1].odd?
            l = j
            @hyphen_passed = j - 1
            @hold_head.link = nil
          end
        end
        if @hyphen_passed.positive?
          loop do
            r = DiscNode.new
            r.link = @hold_head.link
            major_tail = r
            r_count = 0
            while major_tail.link
              major_tail = major_tail.link
              r_count += 1
            end
            i = @hyphen_passed
            @hyf[i] = 0
            # Put the characters hu[l..i] and a hyphen into pre_break(r)
            minor_tail = nil
            r.pre_break = nil
            hyf_node = hf.exists?(@hyf_char)
            c = nil
            if hyf_node
              i += 1
              c = @hu[i]
              @hu[i] = @hyf_char
            end
            while l <= i
              l = reconstitute(l, i, hf.bchar, NON_CHAR) + 1
              next unless @hold_head.link

              if minor_tail.nil?
                r.pre_break = @hold_head.link
              else
                minor_tail.link = @hold_head.link
              end
              minor_tail = @hold_head.link
              minor_tail = minor_tail.link while minor_tail.link
            end
            if hyf_node
              @hu[i] = c
              l = i
              i -= 1
            end
            # Put the characters hu[i+1..] into post_break(r), appending to this
            # list and to major_tail until synchronization has been achieved
            minor_tail = nil
            r.post_break = nil
            c_loc = 0
            unless hf.bchar_label.nil?
              l -= 1
              c = @hu[l]
              c_loc = l
              @hu[l] = 256
            end
            while l < j
              loop do
                l = reconstitute(l, @hn, bchar, NON_CHAR) + 1
                if c_loc.positive?
                  @hu[c_loc] = c
                  c_loc = 0
                end
                if @hold_head.link
                  if minor_tail.nil?
                    r.post_break = @hold_head.link
                  else
                    minor_tail.link = @hold_head.link
                  end
                  minor_tail = @hold_head.link
                  minor_tail = minor_tail.link while minor_tail.link
                end
                break if l >= j
              end
              while l > j
                j = reconstitute(j, @hn, bchar, NON_CHAR) + 1
                major_tail.link = @hold_head.link
                while major_tail.link
                  major_tail = major_tail.link
                  r_count += 1
                end
              end
            end
            # Move pointer s to the end of the current list, and set replace_count(r)
            if r_count > 127
              s.link = r.link
              r.link = nil
            else
              s.link = r
              r.replace_count = r_count
            end
            s = major_tail
            @hyphen_passed = j - 1
            @hold_head.link = nil
            break unless @hyf[j - 1].odd?
          end
        end
        break if j > @hn
      end
      s.link = q
      @init_list = nil
    end

    # ---- §905: reconstitute ---------------------------------------------------
    def reconstitute(j, n, bchar, hchar)
      hf = @hf
      lk = hf.lig_kern
      @hyphen_passed = 0
      t = @hold_head
      w = 0
      @hold_head.link = nil
      cur_rh = NON_CHAR
      lig_stack = nil
      cur_q = nil
      cur_l = nil
      cur_r = nil
      ligature_present = false
      lft_hit = false
      rt_hit = false

      append_charnode = lambda do |c|
        t.link = CharNode.new(hf, c)
        t = t.link
      end
      set_cur_r = lambda do
        cur_r = j < n ? @hu[j + 1] : bchar
        cur_rh = @hyf[j].odd? ? hchar : NON_CHAR
      end
      wrap_lig = lambda do |x|
        if ligature_present
          p = LigatureNode.new(hf, cur_l, cur_q.link)
          if lft_hit
            p.subtype = 2
            lft_hit = false
          end
          if x && lig_stack.nil?
            p.subtype += 1
            rt_hit = false
          end
          cur_q.link = p
          t = p
          ligature_present = false
        end
      end
      pop_lig_stack = lambda do
        if lig_stack.lig_ptr
          t.link = lig_stack.lig_ptr
          t = t.link
          j += 1
        end
        lig_stack = lig_stack.link
        lig_stack.nil? ? set_cur_r.() : (cur_r = lig_stack.char)
      end

      # Set up data structures with the cursor following position j
      cur_l = @hu[j]
      cur_q = t
      if j.zero?
        ligature_present = @init_lig
        p = @init_list
        lft_hit = @init_lft if ligature_present
        while p
          append_charnode.(p.char)
          p = p.link
        end
      elsif cur_l < NON_CHAR
        append_charnode.(cur_l)
      end
      lig_stack = nil
      set_cur_r.()

      loop do # label continue
        action = catch(:lk) do
          # If there's a ligature or kern at the cursor position, update...
          if cur_l == NON_CHAR
            k = hf.bchar_label
            throw :lk, :done if k.nil?
            q = lk[k]
          else
            throw :lk, :done unless hf.exists?(cur_l) && hf.lig_tag?(cur_l)

            k = hf.lig_kern_start(cur_l)
            q = lk[k]
          end
          test_char = cur_rh < NON_CHAR ? cur_rh : cur_r
          loop do
            if q.next_char == test_char && q.skip <= TFM::STOP_FLAG
              if cur_rh < NON_CHAR
                @hyphen_passed = j
                hchar = NON_CHAR
                cur_rh = NON_CHAR
                throw :lk, :continue
              end
              if hchar < NON_CHAR && @hyf[j].odd?
                @hyphen_passed = j
                hchar = NON_CHAR
              end
              if q.op < TFM::KERN_FLAG
                # Carry out a ligature replacement
                lft_hit = true if cur_l == NON_CHAR
                rt_hit = true if j == n && lig_stack.nil?
                case q.op
                when 1, 5
                  cur_l = q.rem
                  ligature_present = true
                when 2, 6
                  cur_r = q.rem
                  if lig_stack
                    lig_stack.char = cur_r
                  else
                    lig_stack = LigItem.new(cur_r)
                    if j == n
                      bchar = NON_CHAR
                    else
                      lig_stack.lig_ptr = CharNode.new(hf, @hu[j + 1])
                    end
                  end
                when 3
                  cur_r = q.rem
                  p = lig_stack
                  lig_stack = LigItem.new(cur_r)
                  lig_stack.link = p
                when 7, 11
                  wrap_lig.(false)
                  cur_q = t
                  cur_l = q.rem
                  ligature_present = true
                else
                  cur_l = q.rem
                  ligature_present = true
                  if lig_stack
                    pop_lig_stack.()
                  elsif j == n
                    throw :lk, :done
                  else
                    append_charnode.(cur_r)
                    j += 1
                    set_cur_r.()
                  end
                end
                throw :lk, :done if q.op > 4 && q.op != 7
                throw :lk, :continue
              end
              w = hf.char_kern(q)
              throw :lk, :done
            end
            if q.skip >= TFM::STOP_FLAG
              throw :lk, :done if cur_rh == NON_CHAR

              cur_rh = NON_CHAR
              throw :lk, :continue
            end
            k += q.skip + 1
            q = lk[k]
          end
        end
        next if action == :continue

        # Append a ligature and/or kern to the translation
        wrap_lig.(rt_hit)
        if w != 0
          t.link = KernNode.new(w)
          t = t.link
          w = 0
        end
        if lig_stack
          cur_q = t
          cur_l = lig_stack.char
          ligature_present = true
          pop_lig_stack.()
          next
        end
        break
      end
      j
    end
  end
end
