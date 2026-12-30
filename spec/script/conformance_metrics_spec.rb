# frozen_string_literal: true

require_relative "../../script/conformance_metrics"

RSpec.describe ConformanceMetrics do
  let(:committed_path) do
    File.expand_path("../../data/conformance_metrics.json", __dir__)
  end
  let(:committed) { JSON.parse(File.read(committed_path)) }
  let(:measured) { JSON.parse(described_class.json) }

  it "matches the committed measurement byte for byte when regenerated" do
    expect(described_class.json).to eq(File.read(committed_path)),
                                    "data/conformance_metrics.json is stale; " \
                                    "run `rake conformance:metrics`"
  end

  it "measures the three shipped language-level profiles in level order" do
    names = measured.fetch("profiles").map { |row| row.fetch("profile") }
    expect(names).to eq(
      %w[postscript-level-1 postscript-level-2 postscript-level-3],
    )
    measured.fetch("profiles").each do |row|
      expect(row.fetch("specification")).to end_with(".pdf")
    end
  end

  it "states a definition for every measure it publishes" do
    expect(measured.fetch("definitions").keys).to match_array(
      %w[available_operators fixture_pass_percent registered_percent
         restricted_operators rules],
    )
    expect(measured.fetch("definitions").values)
      .to all(be_a(String).and(satisfy { |s| s.end_with?(".") }))
  end

  it "derives every percentage from its published counts" do
    measured.fetch("profiles").each do |row|
      expect(row.fetch("rules")).to eq(vocabulary.keywords.size)
      expect(row.fetch("registered")).to be <= row.fetch("rules")
      expected = (100.0 * row.fetch("registered") / row.fetch("rules")).round(1)
      expect(row.fetch("registered_percent")).to eq(expected)
      expect(row.fetch("fixtures")).to be_nil
    end
  end

  it "counts the operators available and restricted at each level" do
    measured.fetch("profiles").each do |row|
      level = row.fetch("profile")[/\d+\z/].to_i
      available = vocabulary.keywords.count do |keyword|
        operator_level = vocabulary.level(keyword)
        operator_level.is_a?(Integer) && operator_level <= level
      end
      available_count = row.fetch("available_operators")
      restricted_count = row.fetch("restricted_operators")
      expect(available_count).to eq(available)
      expect(restricted_count).to eq(vocabulary.keywords.size - available)
      expect(available_count + restricted_count).to eq(row.fetch("rules"))
    end
  end

  def vocabulary
    Eikogram::Postscript::Model::Vocabulary
  end

  it "publishes the data file as the script builds it" do
    expect(measured).to eq(committed)
  end
end
