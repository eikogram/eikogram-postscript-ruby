# frozen_string_literal: true

require "eikogram/postscript"
require_relative "../../../support/ps_fuzz"

# Property: for every generated program that parses,
# serialize(parse(serialize(p))) == serialize(p), byte for byte.
# rubocop:disable RSpec/SpecFilePathFormat
RSpec.describe Eikogram::Postscript::Serializer do
  # rubocop:enable RSpec/SpecFilePathFormat
  let(:seed) { 451_029 }
  let(:count) { PsFuzz::ParserInputs::COUNT }

  def serialize(source)
    Eikogram::Postscript.serialize(Eikogram::Postscript.parse(source),
                                   creator: "Fuzz")
  end

  def expect_stable(sources, label)
    checked = 0
    sources.each_with_index do |source, index|
      once = begin
        serialize(source)
      rescue Eikogram::Postscript::Error
        next # Invalid PostScript is not part of the property.
      end
      context = "seed=#{seed} case=#{label}/#{index} source=#{source.inspect}"
      expect(serialize(once)).to eq(once), context
      checked += 1
    end
    expect(checked).to be > 0
  end

  it "is stable for generated programs" do
    inputs = PsFuzz::ParserInputs.new(seed: seed)
    expect_stable(inputs.generate(count: count), "programs")
  end

  it "is stable for generated DSC documents" do
    inputs = PsFuzz::ParserInputs.new(seed: seed)
    expect_stable(inputs.documents(count: count), "documents")
  end

  it "is stable for strings, hex strings and comments with arbitrary bytes" do
    inputs = PsFuzz::LexerInputs.new(seed: seed)
    expect_stable(inputs.generate(count: count), "lexer")
  end
end
