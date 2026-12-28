# frozen_string_literal: true

require "eikogram/postscript"
require_relative "../../../support/ps_fuzz"

# rubocop:disable RSpec/SpecFilePathFormat
RSpec.describe Eikogram::Postscript, ".parse with structural inputs" do
  # rubocop:enable RSpec/SpecFilePathFormat
  include PsFuzz::ParserChecks

  let(:seed) { Integer(ENV.fetch("SEED", PsFuzz::ParserInputs::SEED)) }
  let(:count) { Integer(ENV.fetch("COUNT", PsFuzz::ParserInputs::COUNT)) }

  it "returns a program or raises only Eikogram::Postscript::Error" do
    expect(count).to be_positive
    inputs = PsFuzz::ParserInputs.new(seed: seed)
    inputs.each_structural(count: count).with_index do |source, index|
      expect_parse(source, index, parse_outcome, seed: seed)
    end
  end

  it "replays the same structural cases for a given seed" do
    inputs = PsFuzz::ParserInputs.new(seed: seed)
    replay = PsFuzz::ParserInputs.new(seed: seed)
    cases = inputs.each_structural(count: 12).to_a
    expect(replay.each_structural(count: 12).to_a).to eq(cases)
  end
end
