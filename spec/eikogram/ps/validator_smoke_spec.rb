# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe Eikogram::Ps::Validator do
  path = File.expand_path("../../../grammars/postscript.json", __dir__)
  corpus = JSON.parse(File.read(path)).fetch("tests")
  kinds = %w[accept reject]
  engines = %i[ruby native]

  # Raw PARG requires a closing ], but the gem accepts a lone [ as a mark.
  plain_mark_input = "[1 2"

  # Capture cases check tokenizer output, not validator acceptance.
  cases = corpus.filter_map do |test|
    kind = test.fetch("kind")
    next unless test.fetch("entry") == "main" && kinds.include?(kind)

    input = test.fetch("input")
    kind = "accept" if input == plain_mark_input
    [kind, input]
  end

  cases.each do |kind, input|
    context "with PARG #{kind} #{input.inspect}" do
      let(:source) { input }

      engines.each do |engine|
        it "validates with #{engine}" do
          if engine == :native && !Eikogram::Ps::Source::NativeEngine.available?
            skip "parsanol native engine unavailable"
          end

          report = Eikogram::Ps.validate(source, engine: engine)
          diagnostics = report.diagnostics
          grammar = diagnostics.select do |diagnostic|
            diagnostic.kind == "grammar"
          end

          expect(grammar.size).to eq(kind == "accept" ? 0 : 1)
          unless grammar.empty?
            expect_grammar_finding(grammar.first, source, engine)
          end
        end
      end

      it "matches accepted reports and rejected diagnostic shapes" do
        skip "parsanol native engine unavailable" unless
          Eikogram::Ps::Source::NativeEngine.available?

        ruby = Eikogram::Ps.validate(source, engine: :ruby)
        native = Eikogram::Ps.validate(source, engine: :native)

        if kind == "accept"
          expect(native.to_h).to eq(ruby.to_h)
        else
          expect(native.valid).to eq(ruby.valid)
          expect(native.summary).to eq(ruby.summary)
          expect(diagnostic_shapes(native)).to eq(diagnostic_shapes(ruby))
        end
      end
    end
  end

  def expect_grammar_finding(diagnostic, source, engine)
    grammar = Eikogram::Ps::Validation::Grammar
    original = grammar.check(source, engine: engine).first
    context = original.to_h.slice(:line, :column, :offset, :rule, :expected)
      .transform_keys(&:to_s).merge("engine" => engine.to_s)

    expect(diagnostic.to_h).to include("message" => original.message,
                                       "context" => context)
  end

  def diagnostic_shapes(report)
    report.diagnostics.map do |diagnostic|
      diagnostic.to_h.slice("severity", "kind", "requirement_id", "citations")
        .merge("keys" => diagnostic.to_h.keys,
               "context_keys" => diagnostic.context.keys)
    end
  end
end
