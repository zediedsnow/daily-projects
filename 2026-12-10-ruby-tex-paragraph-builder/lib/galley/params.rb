# frozen_string_literal: true

module Galley
  # Paragraph and page parameters, defaulting to plain TeX's values.
  class Params
    INTEGERS = {
      pretolerance: 100, tolerance: 200, looseness: 0, line_penalty: 10,
      hyphen_penalty: 50, ex_hyphen_penalty: 50, adj_demerits: 10_000,
      double_hyphen_demerits: 10_000, final_hyphen_demerits: 5000,
      club_penalty: 150, widow_penalty: 150, broken_penalty: 100,
      inter_line_penalty: 0, left_hyphen_min: 2, right_hyphen_min: 3,
      uc_hyph: 1, hang_after: 1, hbadness: 1000, tracing_paragraphs: 0
    }.freeze

    DIMENS = {
      hsize: '6.5in', par_indent: '20pt', emergency_stretch: '0pt',
      hang_indent: '0pt', line_skip_limit: '0pt', hfuzz: '0.1pt',
      overfull_rule: '5pt'
    }.freeze

    GLUES = {
      left_skip: '0pt', right_skip: '0pt', par_fill_skip: '0pt plus 1fil',
      baseline_skip: '12pt', line_skip: '1pt', par_skip: '0pt plus 1pt'
    }.freeze

    attr_accessor(*INTEGERS.keys, *DIMENS.keys, *GLUES.keys, :par_shape)

    def initialize(**overrides)
      INTEGERS.each { |k, v| send("#{k}=", v) }
      DIMENS.each { |k, v| send("#{k}=", Arith.dimen(v)) }
      GLUES.each { |k, v| send("#{k}=", Params.glue(v)) }
      @par_shape = nil
      overrides.each { |k, v| set(k, v) }
    end

    def set(key, value)
      key = key.to_sym
      if GLUES.key?(key)
        send("#{key}=", value.is_a?(GlueSpec) ? value : Params.glue(value))
      elsif DIMENS.key?(key)
        send("#{key}=", value.is_a?(Integer) ? value : Arith.dimen(value))
      elsif INTEGERS.key?(key)
        send("#{key}=", Integer(value))
      elsif key == :par_shape
        @par_shape = value&.map { |i, l| [to_sp(i), to_sp(l)] }
      else
        raise ArgumentError, "unknown parameter #{key}"
      end
    end

    def to_sp(v) = v.is_a?(Integer) ? v : Arith.dimen(v)

    # "3pt plus 1fil minus 2pt" -> GlueSpec; zero glue becomes ZERO_GLUE,
    # exactly as TeX's trap_zero_glue does for glue parameters.
    def self.glue(str)
      m = /\A\s*(\S+?(?:pt|in|pc|cm|mm|bp|dd|cc|sp))(?:\s+plus\s+(\S+))?(?:\s+minus\s+(\S+))?\s*\z/.match(str)
      raise ArgumentError, "bad glue: #{str.inspect}" unless m

      spec = GlueSpec.new(Arith.dimen(m[1]))
      spec.stretch, spec.stretch_order = component(m[2]) if m[2]
      spec.shrink, spec.shrink_order = component(m[3]) if m[3]
      spec.zero? ? ZERO_GLUE : spec
    end

    def self.component(s)
      if (m = /\A([+-]?[\d.]+)(fil+)\z/.match(s))
        [Arith.dimen("#{m[1]}pt"), m[2].length - 2]
      else
        [Arith.dimen(s), NORMAL]
      end
    end
  end
end
