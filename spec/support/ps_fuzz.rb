# frozen_string_literal: true

require "timeout"

# Bounded, reproducible inputs without changing Ruby's global RNG.
module PsFuzz
  class LexerInputs
    ESCAPES = [
      '\\n', '\\r', '\\t', '\\b', '\\f', '\\\\', '\\(', '\\)',
      "\\\n", "\\\r", "\\\r\n", '\\q', '\\8', '\\9'
    ].freeze
    HEX_DIGITS = "0123456789abcdefABCDEF".chars.freeze
    HEX_SPACE = ["", " ", "\t", "\r", "\n", "\f"].freeze
    HEX_JUNK = ['g', '%', '(', '\\', "\xff".b].freeze

    def initialize(seed:)
      @random = Random.new(seed)
    end

    # Cycle through families so even a small run exercises each scanner.
    def generate(count:)
      Array.new(count) do |index|
        case index % 4
        when 0 then literal_string
        when 1 then hex_string
        when 2 then comment
        when 3 then mixed_source
        end
      end
    end

    private

    def mixed_source
      [literal_string, hex_string, comment].shuffle(random: @random).join("\n")
    end

    def literal_string
      body = string_body
      depth = @random.rand(1..5)
      nested = ("(" * depth) + body + (")" * depth)
      case @random.rand(4)
      when 0 then nested
      when 1 then nested.byteslice(0, nested.bytesize - 1)
      when 2 then "(#{body}\\" # Stray backslash at EOF.
      when 3 then "#{nested})" # Unmatched closing parenthesis.
      end
    end

    def string_body
      octals = (1..3).map do |width|
        digits = Array.new(width) { @random.rand(8).to_s }.join
        "\\#{digits}"
      end
      parts = ESCAPES + octals + ["100%", random_bytes]
      parts.shuffle(random: @random).join
    end

    def hex_string
      # Odd counts are intentional; the lexer keeps the final nibble.
      digits = Array.new((2 * @random.rand(0..12)) + 1) do
        HEX_DIGITS.sample(random: @random) + HEX_SPACE.sample(random: @random)
      end.join
      case @random.rand(4)
      when 0 then "<#{digits}>"
      when 1 then "<#{digits}"
      when 2 then "<#{digits}#{HEX_JUNK.sample(random: @random)}>"
      when 3 then "<>"
      end
    end

    def comment
      prefix = ["% ", "%%"].sample(random: @random)
      ending = ["", "\n", "\r", "\r\n"].sample(random: @random)
      "#{prefix}() <> \\ % #{random_bytes}#{ending}(after) 42"
    end

    def random_bytes
      Array.new(@random.rand(0..16)) { @random.rand(256) }.pack("C*")
    end
  end

  class ParserInputs
    SEED = 451_028
    COUNT = Integer(ENV.fetch("PS_FUZZ_COUNT", "100"))

    def initialize(seed:)
      @random = Random.new(seed)
    end

    def generate(count:)
      Array.new(count) do
        value = @random.rand(-100..100).to_s
        @random.rand(1..6).times do
          value = case @random.rand(3)
                  when 0 then "{ #{value} }"
                  when 1 then "[ #{value} (item) ]"
                  when 2 then "<< /item #{value} >>"
                  end
        end
        "#{value} pop #{@random.rand(100)} #{@random.rand(100)} moveto"
      end
    end

    def documents(count:)
      Array.new(count) do
        width = @random.rand(1..999)
        height = @random.rand(1..999)
        lines = ["%%Title: Drawing #{width}", "%%Creator: PsFuzz",
                 "%%BoundingBox: 0 0 #{width} #{height}",
                 "%%HiResBoundingBox: 0 0 #{width}.5 #{height}.5",
                 "%%LanguageLevel: #{@random.rand(1..3)}"]
        ending = ["\n", "\r\n"].sample(random: @random)
        ["%!PS-Adobe-3.0", *lines.shuffle(random: @random),
         "%%EndComments", "showpage", "%%EOF"].join(ending)
      end
    end
  end

  module ParserChecks
    def expect_parse(source, index, expected)
      context = "seed=#{ParserInputs::SEED} case=#{index}"
      result = nil
      before = GC.stat(:total_allocated_objects)
      expect { result = parse_case(source) }.not_to raise_error, context
      expect_allocations(before, source.bytesize, context)
      expect(result).to expected, context
    end

    def expect_allocations(before, bytes, context)
      allocated = GC.stat(:total_allocated_objects) - before
      # Allow startup overhead and per-byte work on large hex literals.
      ceiling = 500_000 + (bytes * 10)
      expect(allocated).to be < ceiling, context
    end

    def parse_case(source)
      Timeout.timeout(5) { Eikogram::Postscript.parse(source) }
    rescue Eikogram::Postscript::Error => e
      e
    end

    def parse_outcome
      be_a(Eikogram::Postscript::Model::Program).or be_a(Eikogram::Postscript::Error)
    end
  end
end
