# frozen_string_literal: true

require "spec_helper"
require "yaml"

# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "data/dsc_keywords.yml" do
  let(:path) { File.expand_path("../../data/dsc_keywords.yml", __dir__) }
  let(:keywords) { YAML.safe_load_file(path).fetch("keywords") }

  def keywords_for(use)
    keywords.select { |_name, entry| entry.fetch("use") == use }
  end

  it "has only a top-level keywords hash" do
    expect(YAML.safe_load_file(path).keys).to eq(["keywords"])
  end

  it "lists the DSC keywords the gem recognizes" do
    expect(keywords.keys).to contain_exactly(
      "+", "BeginFont", "BeginResource", "BoundingBox", "CreationDate",
      "Creator", "DocumentNeededResources", "EOF", "EndComments", "EndFont",
      "EndResource", "HiResBoundingBox", "LanguageLevel", "Pages", "Title"
    )
  end

  it "sorts keywords in byte order" do
    expect(keywords.keys).to eq(keywords.keys.sort)
  end

  it "gives every keyword exactly a use and an example" do
    expect(keywords.values.map(&:keys)).to all(contain_exactly("use",
                                                               "example"))
  end

  it "uses only the header, structure and resource uses" do
    expect(keywords.values.map { |entry| entry.fetch("use") }.uniq)
      .to contain_exactly("header", "structure", "resource")
  end

  it "gives every keyword an example comment line for that keyword" do
    expect(keywords).to all(satisfy do |name, entry|
      entry.fetch("example").match?(/\A%%#{Regexp.escape(name)}(?::|\s|\z)/)
    end)
  end

  it "parses every header and structure example without a custom entry" do
    keywords_for("header").merge(keywords_for("structure"))
      .each_value do |entry|
        header = Eikogram::Postscript.parse("#{entry.fetch('example')}\n").header
        expect(header.custom).to be_empty, entry.fetch("example")
      end
  end

  it "keeps an unlisted keyword as a custom header entry" do
    header = Eikogram::Postscript.parse("%%FooBar: 1\n").header
    expect(header.custom).to eq("FooBar: 1" => true)
  end

  it "finds the fonts named by the resource examples" do
    examples = keywords_for("resource").values.map { |entry| entry["example"] }
    needed = examples.grep(/\A%%DocumentNeededResources/)
    continued = examples.grep(/\A%%\+/)
    source = (needed + continued + (examples - needed - continued))
      .join("\n") << "\n"
    names = Eikogram::Postscript::FontInventory
      .call(Eikogram::Postscript.parse(source)).map(&:name)

    expect(names).to include("Times-Roman", "Courier", "Helvetica")
  end
end
