# frozen_string_literal: true

require "eikogram/postscript"
require_relative "../../../support/ps_fuzz"

# Fuzz specs are grouped separately from the source unit specs.
# rubocop:disable RSpec/SpecFilePathFormat
RSpec.describe Eikogram::Postscript::Source::Lexer do
  # rubocop:enable RSpec/SpecFilePathFormat
  it "tokenizes generated inputs or raises only Eikogram::Postscript::Error" do
    seed = 45_1027
    inputs = PsFuzz::LexerInputs.new(seed: seed).generate(count: 100)

    inputs.each_with_index do |source, index|
      context = "seed=#{seed} case=#{index} source=#{source.inspect}"
      expect do
        described_class.tokenize(source)
      rescue Eikogram::Postscript::Error
        # Invalid PostScript is an expected outcome; other exceptions fail.
        nil
      end.not_to raise_error, context
    end
  end

  it "reproduces the same inputs with the same seed" do
    first = PsFuzz::LexerInputs.new(seed: 45_1027).generate(count: 12)
    repeated = PsFuzz::LexerInputs.new(seed: 45_1027).generate(count: 12)
    different = PsFuzz::LexerInputs.new(seed: 45_1028).generate(count: 12)

    expect(repeated).to eq(first)
    expect(different).not_to eq(first)
  end
end
