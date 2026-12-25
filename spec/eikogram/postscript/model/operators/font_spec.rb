# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Model::Operators::Font do
  let(:stack) { Eikogram::Postscript::Source::OperandStack.new }

  {
    Selectfont: [2, 0],
    Glyphshow: [1, 0],
    Xshow: [2, 0],
    Yshow: [2, 0],
    Cshow: [2, 0],
    Rootfont: [0, 1],
    Setcachedevice2: [10, 0],
    Findencoding: [1, 1],
  }.each do |name, (consumes, produces)|
    it "models the stack effect of #{name.downcase}" do
      klass = described_class.const_get(name)
      stack.push(:previous)
      consumes.times { |i| stack.push(i) }
      op = klass.from_operands(stack)

      expect(op.keyword).to eq(name.downcase.to_s)
      expect([klass.consumes, klass.produces]).to eq([consumes, produces])
      expect(stack.to_a).to eq([:previous])
    end
  end

  it "retains the font name and size from selectfont" do
    op = Eikogram::Postscript.parse("/Helvetica 12 selectfont").body.last
    expect(op).to be_a(described_class::Selectfont)
    expect(op.name.value).to eq("Helvetica")
    expect(op.size.value).to eq(12)
  end

  it "preserves the matrix form of selectfont" do
    source = "/Helvetica [12 0 0 10 0 0] selectfont"
    op = Eikogram::Postscript.parse(source).body.last
    expect(op.size.map(&:value)).to eq([12, 0, 0, 10, 0, 0])
  end

  it "retains the glyph name" do
    op = Eikogram::Postscript.parse("/Aacute glyphshow").body.last
    expect(op.name.value).to eq("Aacute")
  end

  %w[xshow yshow].each do |keyword|
    it "retains the text and displacements for #{keyword}" do
      op = Eikogram::Postscript.parse("(AB) [4 5] #{keyword}").body.last
      expect(op.text.value).to eq("AB")
      expect(op.displacements.map(&:value)).to eq([4, 5])
    end
  end

  it "reads the procedure before the text for cshow" do
    op = Eikogram::Postscript.parse("{ pop } (AB) cshow").body.last
    expect(op.procedure.body.first.keyword).to eq("pop")
    expect(op.text.value).to eq("AB")
  end

  it "reads both widths, the bounding box and the origin in order" do
    1.upto(10) { |number| stack.push(number) }
    op = described_class::Setcachedevice2.from_operands(stack)
    expect(op).to have_attributes(w0x: 1, w0y: 2, llx: 3, lly: 4, urx: 5,
                                  ury: 6, w1x: 7, w1y: 8, vx: 9, vy: 10)
  end

  { "/StandardEncoding" => "StandardEncoding",
    "/ISOLatin1Encoding" => "ISOLatin1Encoding",
    "(x)" => "x" }.each do |operand, key|
    it "preserves the findencoding key for #{operand}" do
      op = Eikogram::Postscript.parse("#{operand} findencoding").body.last
      expect(op).to be_a(described_class::Findencoding)
      expect(op.key.value).to eq(key)
    end
  end

  describe "::Findfont" do
    it "pops the font name, produces 1" do
      stack.push("Helvetica")
      op = described_class::Findfont.from_operands(stack)
      expect(op.name).to eq("Helvetica")
      expect(described_class::Findfont.produces).to eq(1)
    end
  end

  describe "::Scalefont" do
    it "pops size then font" do
      stack.push("font_ref")
      stack.push(14)
      op = described_class::Scalefont.from_operands(stack)
      expect(op.size).to eq(14)
      expect(op.font).to eq("font_ref")
    end
  end

  describe "::Setfont" do
    it "pops the font ref" do
      stack.push("font_ref")
      op = described_class::Setfont.from_operands(stack)
      expect(op.font).to eq("font_ref")
    end
  end

  describe "::Show" do
    it "pops the text" do
      stack.push("Hello")
      op = described_class::Show.from_operands(stack)
      expect(op.text).to eq("Hello")
    end
  end
end
