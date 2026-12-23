# frozen_string_literal: true

require "spec_helper"

# The spec mirrors lib/.../literals/string.rb, the file the class lives in.
# rubocop:disable RSpec/SpecFilePathFormat
RSpec.describe Eikogram::Postscript::Model::Literals::StringLiteral do
  # rubocop:enable RSpec/SpecFilePathFormat
  def literal(value)
    described_class.new(value)
  end

  describe "#bytes" do
    it "is the value as a frozen ASCII-8BIT string" do
      bytes = literal("café").bytes
      expect(bytes.encoding).to eq(Encoding::BINARY)
      expect(bytes).to be_frozen
      expect(bytes).to eq("caf\xC3\xA9".b)
    end
  end

  describe "#value" do
    it "stays equal to a plain string for ASCII content" do
      expect(literal("abc".b).value).to eq("abc")
    end
  end

  describe "#ascii_only?" do
    it "is true for ASCII bytes only" do
      expect(literal("abc".b)).to be_ascii_only
      expect(literal("caf\xE9".b)).not_to be_ascii_only
    end
  end

  describe "#text" do
    it "reads valid UTF-8 bytes as a frozen UTF-8 string" do
      text = literal("caf\xC3\xA9".b).text
      expect(text).to eq("café")
      expect(text.encoding).to eq(Encoding::UTF_8)
      expect(text).to be_frozen
    end

    it "is nil when the bytes are not valid UTF-8" do
      expect(literal("caf\xE9".b).text).to be_nil
    end
  end

  describe "equality" do
    it "compares by bytes across encodings" do
      utf8 = literal("café")
      binary = literal("caf\xC3\xA9".b)
      expect(utf8).to eq(binary)
      expect(utf8).to eql(binary)
      expect(utf8.hash).to eq(binary.hash)
    end

    it "treats ASCII values in any encoding as equal" do
      expect(literal("abc")).to eq(literal("abc".b))
      expect(literal("abc").hash).to eq(literal("abc".b).hash)
    end

    it "tells different bytes apart" do
      expect(literal("caf\xE9".b)).not_to eq(literal("café"))
    end

    it "finds a literal as a hash key whatever its encoding" do
      table = { literal("café") => 1 }
      expect(table[literal("caf\xC3\xA9".b)]).to eq(1)
    end

    it "is never equal to a plain string" do
      expect(literal("abc")).not_to eq("abc")
    end
  end

  it "parses '(caf\\351)' into a literal with binary bytes" do
    program = Eikogram::Postscript.parse('(caf\351) pop')
    node = program.body.first
    expect(node).to be_a(described_class)
    expect(node.bytes).to eq("caf\xE9".b)
    expect(node.text).to be_nil
  end
end
