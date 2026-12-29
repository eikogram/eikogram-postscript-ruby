# frozen_string_literal: true

require "eikogram/postscript"
require_relative "../../../support/ps_fuzz"

# rubocop:disable RSpec/SpecFilePathFormat
RSpec.describe Eikogram::Postscript, ".parse" do
  # rubocop:enable RSpec/SpecFilePathFormat
  include PsFuzz::ParserChecks

  let(:seed) { PsFuzz::ParserInputs::SEED }

  it "parses generated programs with nested literals" do
    inputs = PsFuzz::ParserInputs.new(seed: seed)
    programs = inputs.generate(count: PsFuzz::ParserInputs::COUNT)
    programs.each_with_index do |source, index|
      expect_parse(source, index, be_a(Eikogram::Postscript::Model::Program))
    end
  end

  it "reproduces programs and DSC documents from the same seed" do
    first = PsFuzz::ParserInputs.new(seed: seed)
    repeated = PsFuzz::ParserInputs.new(seed: seed)
    expect(first.generate(count: 12)).to eq(repeated.generate(count: 12)),
                                         "seed=#{seed} case=programs"
    expect(first.documents(count: 12)).to eq(repeated.documents(count: 12)),
                                          "seed=#{seed} case=documents"
  end

  it "handles incomplete literals and stray delimiters" do
    [
      "{ 1", # Unclosed procedure.
      "[ 1", # Unclosed array.
      "<< /x 1", # Unclosed dictionary.
      "}", # Stray procedure closer.
      "]", # Stray array closer.
      ">>", # Stray dictionary closer.
      "(unfinished", # Unterminated string.
      "<abc", # Unterminated hex string.
    ].each_with_index do |source, index|
      expect_parse(source, index, parse_outcome)
    end
  end

  it "bounds allocation while reading a megabyte of hex digits" do
    expect_parse("<#{'ab' * 524_288}>", "large-hex", parse_outcome)
  end

  it "reports a recursion limit for deeply nested native procedures" do
    skip "parsanol native engine unavailable" unless
      Eikogram::Postscript::Source::NativeEngine.available?

    source = ("{" * 200) + ("}" * 200)
    expect { described_class.parse(source, engine: :native) }
      .to raise_error(Eikogram::Postscript::RecursionLimitError)
  end

  it "reports a recursion limit when validating deeply nested procedures" do
    source = ("{" * 500) + ("}" * 500)
    expect { described_class.validate(source) }
      .to raise_error(Eikogram::Postscript::RecursionLimitError)
  end

  { procedure: ["{ ", " }"], array: ["[ ", " ]"],
    dictionary: ["<< /x ", " >>"] }.each do |kind, (opening, closing)|
    (-1..1).each do |offset|
      it "checks #{kind} nesting at the limit plus #{offset}" do
        max_depth = Eikogram::Postscript::Source::AstBuilder::MAX_PROC_DEPTH
        depth = max_depth + offset
        source = "#{opening * depth}1#{closing * depth}"
        expected = if offset.positive?
                     Eikogram::Postscript::RecursionLimitError
                   else
                     Eikogram::Postscript::Model::Program
                   end
        expect_parse(source, "#{kind}-#{depth}", be_a(expected))
      end
    end
  end
end
