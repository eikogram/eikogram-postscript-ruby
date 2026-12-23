# frozen_string_literal: true

require_relative "../../script/operator_inventory"

RSpec.describe OperatorInventory do
  let(:keywords) { Eikogram::Postscript::Model::Vocabulary.keywords }
  let(:expected_rows) do
    keywords.to_h { |keyword| [keyword.gsub("|") { "\\|" }, 1] }
  end

  it "matches the committed operator inventory" do
    path = described_class::DOC
    committed = File.read(path) if File.file?(path)

    expect(committed).to eq(described_class.render),
                         "Run bundle exec rake vocabulary:doc"
  end

  it "includes each vocabulary keyword in exactly one table row" do
    rows = described_class.render.scan(/^\|`\+(.*?)\+` \|/).flatten

    expect(rows.tally).to eq(expected_rows)
  end

  it "reports stable modeled/total counts for each introduction level" do
    expect(described_class.totals_line).to eq(
      "313 operators; 127 with a gem class; " \
      "186 represented as UnknownOperator. " \
      "By introduction level (modeled/total): " \
      "level 1: 118/161, level 2: 8/113, level 3: 1/39.",
    )
  end

  it "counts registered classes within each level independently" do
    allow(Eikogram::Postscript::Model::Vocabulary).to receive(:keywords)
      .and_return(%w[shfill xyshow moveto selectfont])

    expect(described_class.totals_line).to eq(
      "4 operators; 3 with a gem class; " \
      "1 represented as UnknownOperator. " \
      "By introduction level (modeled/total): " \
      "level 1: 1/1, level 2: 1/2, level 3: 1/1.",
    )
  end

  it "keeps empty levels and reports unknown levels separately" do
    vocabulary = Eikogram::Postscript::Model::Vocabulary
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
    gemspec = File.expand_path("../../eikogram-postscript.gemspec", __dir__)
    files = Gem::Specification.load(gemspec).files

    expect(files.grep(%r{\A(?:rakelib|script)/})).to be_empty
  end
end
