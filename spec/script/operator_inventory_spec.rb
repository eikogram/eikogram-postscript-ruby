# frozen_string_literal: true

require "tmpdir"
require_relative "../../script/operator_inventory"

RSpec.describe OperatorInventory do
  let(:keywords) { Eikogram::Ps::Model::Vocabulary.keywords }
  let(:expected_rows) do
    keywords.to_h { |keyword| [keyword.gsub("|") { "\\|" }, 1] }
  end

  it "matches the committed operator inventory" do
    path = described_class::DOC
    committed = File.read(path) if File.file?(path)

    expect(committed).to eq(described_class.render),
                         "Run bundle exec rake vocabulary:doc"
  end

  it "lists every registered class in the committed inventory" do
    operators = Eikogram::Ps::Model::Operators.load_all!
    classes = operators.keywords.map { |name| operators[name].name }
    rows = File.read(described_class::DOC)
    listed = rows.scan(/\|`(Eikogram::Ps::.*?)`$/).flatten

    expect(listed).to match_array(classes)
  end

  describe "coverage counters" do
    let(:path) { described_class::COVERAGE_DATA }
    let(:committed) { File.read(path) if File.file?(path) }

    it "matches the committed data/coverage.yml" do
      expect(committed).to eq(described_class.render_coverage),
                           "Run bundle exec rake vocabulary:coverage"
    end

    it "is stale when a checked-in count is edited by hand" do
      Dir.mktmpdir do |dir|
        file = File.join(dir, "coverage.yml")
        fresh = described_class.render_coverage(file)
        tampered = fresh.sub(/modeled: \d+/) { "modeled: 9999" }
        File.write(file, tampered)

        expect(tampered).not_to eq(described_class.render_coverage(file))
        expect(described_class.render_coverage(file)).to eq(fresh)
      end
    end

    it "retains the 0.2.6 counters, which matched 0.2.5 at every level" do
      history = YAML.safe_load(committed)

      expect(history.fetch("0.2.6")).to eq(history.fetch("0.2.5"))
    end

    it "records the live registry counts for the current version" do
      current = YAML.safe_load(committed).fetch(Eikogram::Ps::VERSION)

      expect(current).to eq(described_class.counters)
    end

    it "agrees with the totals line in docs/operators.adoc" do
      current = YAML.safe_load(committed).fetch(Eikogram::Ps::VERSION)

      expect(File.read(described_class::DOC))
        .to include(described_class.totals_line(current))
    end

    it "keeps entries for earlier versions" do
      Dir.mktmpdir do |dir|
        file = File.join(dir, "coverage.yml")
        File.write(file, { "0.0.1" => { "total" => 1 } }.to_yaml)

        data = YAML.safe_load(described_class.render_coverage(file))

        expect(data.keys).to eq(["0.0.1", Eikogram::Ps::VERSION])
      end
    end
  end

  it "includes each vocabulary keyword in exactly one table row" do
    rows = described_class.render.scan(/^\|`\+(.*?)\+` \|/).flatten

    expect(rows.tally).to eq(expected_rows)
  end

  it "reports stable modeled/total counts for each introduction level" do
    expect(described_class.totals_line).to eq(
      "381 operators; 193 with a gem class; " \
      "188 represented as UnknownOperator. " \
      "By introduction level (modeled/total): " \
      "level 1: 139/229, level 2: 49/113, level 3: 5/39.",
    )
  end

  it "counts registered classes within each level independently" do
    allow(Eikogram::Ps::Model::Vocabulary).to receive(:keywords)
      .and_return(%w[shfill xyshow moveto setcacheparams])

    expect(described_class.totals_line).to eq(
      "4 operators; 3 with a gem class; " \
      "1 represented as UnknownOperator. " \
      "By introduction level (modeled/total): " \
      "level 1: 1/1, level 2: 1/2, level 3: 1/1.",
    )
  end

  it "keeps empty levels and reports unknown levels separately" do
    vocabulary = Eikogram::Ps::Model::Vocabulary
    entry = vocabulary::Entry
    allow(vocabulary).to receive(:keywords)
      .and_return(%w[moveto future_operator])
    allow(vocabulary).to receive(:entry).and_call_original
    allow(vocabulary).to receive(:entry)
      .with("future_operator")
      .and_return(entry.new(level: nil))
    expect(described_class.totals_line).to eq(
      "2 operators; 1 with a gem class; " \
      "1 represented as UnknownOperator. " \
      "By introduction level (modeled/total): " \
      "level 1: 1/1, level 2: 0/0, level 3: 0/0, unknown: 0/1.",
    )
  end

  it "keeps the generator and its rake task out of the gem" do
    gemspec = File.expand_path("../../eikogram-ps.gemspec", __dir__)
    files = Gem::Specification.load(gemspec).files

    expect(files.grep(%r{\A(?:rakelib|script)/})).to be_empty
  end
end
