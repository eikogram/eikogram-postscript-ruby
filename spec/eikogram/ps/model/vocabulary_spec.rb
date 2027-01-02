# frozen_string_literal: true

require "spec_helper"
require "yaml"

RSpec.describe Eikogram::Ps::Model::Vocabulary do
  let(:guide) { YAML.safe_load_file(described_class::GUIDE).fetch("operators") }
  let(:overrides) do
    YAML.safe_load_file(described_class::OVERRIDES).fetch("operators")
  end
  let(:plrm) { YAML.safe_load_file(described_class::PLRM).fetch("operators") }

  describe ".entry" do
    it "reads moveto from the Guide" do
      entry = described_class.entry("moveto")

      expect(entry).to be_a(described_class::Entry)
      expect(entry.keyword).to eq("moveto")
      expect(entry.level).to eq(1)
      expect(entry.source).to eq(:guide)
      expect(entry.categories).to eq(["path-construction"])
    end

    it "overrides ashow's missing level and keeps its Guide categories" do
      entry = described_class.entry("ashow")

      expect(entry.level).to eq(1)
      expect(entry.source).to eq(:override)
      expect(entry.categories).to eq(["font-text"])
    end

    it "prefers the shfill override to the PLRM" do
      entry = described_class.entry("shfill")

      expect(entry.level).to eq(3)
      expect(entry.source).to eq(:override)
      expect(entry.categories).to eq(["painting"])
    end

    it "preserves the override's empty categories for currentglobal" do
      expect(described_class.entry("currentglobal").categories).to eq([])
    end

    it "uses the PLRM when an operator has no Guide entry or override" do
      allow(described_class).to receive(:operators).and_call_original
      allow(described_class).to receive(:operators)
        .with(described_class::OVERRIDES).and_return(overrides.except("shfill"))

      entries = described_class.send(:load_entries)
      expect(entries.fetch("shfill")).to have_attributes(
        level: 3, categories: ["painting"], source: :plrm,
      )
    end

    it "returns nil for unknown keywords" do
      expect(described_class.entry("nonsense_12345")).to be_nil
    end

    it "freezes entries, keywords, categories, and category strings" do
      described_class.keywords.each do |keyword|
        entry = described_class.entry(keyword)

        expect(entry).to be_frozen
        expect(entry.keyword).to be_frozen
        expect(entry.categories).to be_frozen
        expect(entry.categories).to all(be_a(String).and(be_frozen))
      end
    end

    it "reuses the loaded entries" do
      entry = described_class.entry("moveto")

      expect(described_class.entry("moveto")).to equal(entry)
    end
  end

  describe ".level" do
    it "preserves every Guide level, including those supplied by overrides" do
      guide.each do |keyword, fields|
        level = fields.fetch("level") || overrides.fetch(keyword).fetch("level")
        expect(described_class.entry(keyword)).to have_attributes(
          level: level, categories: fields.fetch("categories"),
        )
      end
    end

    it "returns the corrected level for setblackgeneration" do
      expect(described_class.level("setblackgeneration")).to eq(2)
    end

    it "returns the Guide level for index" do
      expect(described_class.level("index")).to eq(1)
    end

    it "returns nil for unknown keywords" do
      expect(described_class.level("nonsense_12345")).to be_nil
    end
  end

  describe ".keywords" do
    let(:keywords) { described_class.keywords }

    it "counts each operator once at its introduction level" do
      expect(keywords.size).to eq(381)
      expect(keywords.map { |name| described_class.level(name) }.tally)
        .to eq(1 => 229, 2 => 113, 3 => 39)
    end

    it "records the full set of names, levels and categories in the PLRM" do
      levels = keywords.to_h { |name| [name, described_class.level(name)] }

      expect(plrm.transform_values { |fields| fields.fetch("level") })
        .to eq(levels)
      categories = plrm.values.map { |fields| fields.fetch("categories") }
      expect(categories).to all(be_an(Array).and(satisfy(&:any?)))
      expect(categories.flatten).to all(a_string_matching(/\S/))
    end

    it "returns a frozen, sorted union of all three files' operator names" do
      additions = (overrides.keys | plrm.keys) - guide.keys

      expect(guide.size).to eq(163)
      expect(keywords.size).to eq(guide.size + additions.size)
      expect(keywords).to eq((guide.keys | overrides.keys | plrm.keys).sort)
      expect(keywords).to eq(keywords.sort)
      expect(keywords).to be_frozen
      expect(keywords).to all(be_a(String).and(be_frozen))
    end
  end

  describe "gem packaging" do
    it "includes all three vocabulary data files" do
      path = File.expand_path("../../../../eikogram-ps.gemspec",
                              __dir__)
      specification = Gem::Specification.load(path)

      expect(specification.files).to include(
        "data/guide_operators.yml",
        "data/operator_overrides.yml",
        "data/plrm_operators.yml",
      )
    end
  end
end
