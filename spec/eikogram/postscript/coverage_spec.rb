# frozen_string_literal: true

require "spec_helper"
require "yaml"

RSpec.describe Eikogram::Postscript::Coverage do
  let(:data_path) { File.expand_path("../../../data/coverage.yml", __dir__) }
  let(:doc_path) { File.expand_path("../../../docs/operators.adoc", __dir__) }

  it "returns deeply frozen counts" do
    counts = described_class.call

    expect(counts).to be_frozen
    expect(counts["levels"]).to be_frozen
    expect(counts["levels"]["1"]).to be_frozen
  end

  it "counts operators per introduction level" do
    counts = described_class.call

    expect(counts["operators"]).to eq("modeled" => 124, "total" => 313)
    expect(counts["levels"]["1"]).to eq("modeled" => 118, "total" => 161)
    expect(counts["levels"].keys).to eq(%w[1 2 3])
  end

  it "agrees with the totals line in docs/operators.adoc" do
    counts = described_class.call
    doc = File.read(doc_path)
    levels = counts["levels"].map do |level, c|
      "level #{level}: #{c['modeled']}/#{c['total']}"
    end.join(", ")

    expect(doc).to include(
      "#{counts.dig('operators', 'total')} operators; " \
      "#{counts.dig('operators', 'modeled')} with a gem class",
    )
    expect(doc).to include(levels)
  end

  it "keeps data/coverage.yml up to date" do
    committed = File.read(data_path) if File.file?(data_path)

    expect(committed).to eq(described_class.to_yaml),
                         "Run bundle exec rake coverage:write"
  end

  it "writes sorted keys that load back to the counts" do
    loaded = YAML.safe_load(described_class.to_yaml)

    expect(loaded).to eq(described_class.call)
    expect(loaded.keys).to eq(loaded.keys.sort)
  end
end
