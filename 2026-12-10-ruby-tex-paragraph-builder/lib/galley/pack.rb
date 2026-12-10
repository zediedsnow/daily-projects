# frozen_string_literal: true

module Galley
  # hpack (§649-667), vpack (§668) and append_to_vlist (§679).
  module Pack
    module_function

    # Package the hlist p into a box of width w ("exactly").  Reports
    # loose/tight/underfull/overfull boxes to the log the way TeX does and
    # appends the \overfullrule.
    def hpack(p, w, params, log: nil, lines: nil)
      r = HListNode.new
      r.list = p
      h = d = x = 0
      total_stretch = [0, 0, 0, 0]
      total_shrink = [0, 0, 0, 0]
      q = p
      while q
        case q
        when CharNode, LigatureNode
          f = q.font
          x += f.width(q.char)
          s = f.height(q.char)
          h = s if s > h
          s = f.depth(q.char)
          d = s if s > d
        when BoxNode, RuleNode
          x += q.width
          s = q.is_a?(RuleNode) ? 0 : q.shift
          h = q.height - s if q.height - s > h
          d = q.depth + s if q.depth + s > d
        when GlueNode
          g = q.spec
          x += g.width
          total_stretch[g.stretch_order] += g.stretch
          total_shrink[g.shrink_order] += g.shrink
        when KernNode
          x += q.width
        end
        q = q.link
      end
      r.height = h
      r.depth = d
      r.width = w
      x = w - x # the excess to be made up
      report = nil
      if x.zero?
        r.glue_sign = NORMAL
        r.glue_order = NORMAL
        r.glue_set = 0.0
      elsif x.positive?
        o = order_of(total_stretch)
        r.glue_order = o
        r.glue_sign = STRETCHING
        if total_stretch[o] != 0
          r.glue_set = Arith.glue_ratio(x, total_stretch[o])
        else
          r.glue_sign = NORMAL
          r.glue_set = 0.0
        end
        if o == NORMAL && r.list
          bad = Arith.badness(x, total_stretch[NORMAL])
          if bad > params.hbadness
            report = [bad > 100 ? 'Underfull' : 'Loose', " \\hbox (badness #{bad}"]
          end
        end
      else
        o = order_of(total_shrink)
        r.glue_order = o
        r.glue_sign = SHRINKING
        if total_shrink[o] != 0
          r.glue_set = Arith.glue_ratio(-x, total_shrink[o])
        else
          r.glue_sign = NORMAL
          r.glue_set = 0.0
        end
        if total_shrink[o] < -x && o == NORMAL && r.list
          r.glue_set = 1.0
          over = -x - total_shrink[NORMAL]
          if over > params.hfuzz || params.hbadness < 100
            if params.overfull_rule.positive? && over > params.hfuzz
              t = r.list
              t = t.link while t.link
              t.link = RuleNode.new(params.overfull_rule)
            end
            report = ['Overfull', " \\hbox (#{Arith.scaled(over)}pt too wide"]
          end
        elsif o == NORMAL && r.list
          bad = Arith.badness(-x, total_shrink[NORMAL])
          report = ['Tight', " \\hbox (badness #{bad}"] if bad > params.hbadness
        end
      end
      if report && log
        log.print_ln
        log.print_nl(report[0])
        log.print(report[1])
        log.print(') in paragraph at lines ')
        log.print("#{lines ? lines[0] : 0}--#{lines ? lines[1] : 0}")
        log.print_ln
        log.font_in_short_display = nil
        log.short_display(r.list)
        log.print_ln
        log.begin_diagnostic
        log.show_box(r)
        log.end_diagnostic(true)
      end
      r
    end

    def order_of(totals)
      if totals[FILLL] != 0 then FILLL
      elsif totals[FILL] != 0 then FILL
      elsif totals[FIL] != 0 then FIL
      else NORMAL
      end
    end

    # A vertical list under construction (internal vertical mode).
    class VList
      attr_reader :head, :tail
      attr_accessor :prev_depth

      def initialize(params)
        @params = params
        @head = Node.new
        @tail = @head
        @prev_depth = IGNORE_DEPTH
      end

      def append(node)
        @tail.link = node
        @tail = node
      end

      def append_box(b)
        if @prev_depth > IGNORE_DEPTH
          bs = @params.baseline_skip
          d = bs.width - @prev_depth - b.height
          g = if d < @params.line_skip_limit
                GlueNode.new(@params.line_skip, 'lineskip')
              else
                spec = bs.dup_spec
                spec.width = d
                GlueNode.new(spec, 'baselineskip')
              end
          append(g)
        end
        append(b)
        @prev_depth = b.depth
      end

      # vpack(link(head), 0, additional): a box of natural size
      def vpack
        r = VListNode.new
        r.list = @head.link
        w = d = x = 0
        p = r.list
        while p
          case p
          when BoxNode, RuleNode
            x += d + p.height
            d = p.depth
            s = p.is_a?(RuleNode) ? 0 : p.shift
            w = p.width + s if p.width + s > w
          when GlueNode
            x += d
            d = 0
            x += p.spec.width
          when KernNode
            x += d + p.width
            d = 0
          end
          p = p.link
        end
        r.width = w
        r.height = x
        r.depth = d
        r
      end
    end
  end
end
