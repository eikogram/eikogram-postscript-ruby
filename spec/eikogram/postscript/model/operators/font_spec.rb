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

  describe "::Selectfont" do
    it "accepts the original size keyword for direct construction" do
      op = described_class::Selectfont.new(name: "Helvetica", size: 12)

      expect(op).to have_attributes(name: "Helvetica", size: 12, scale: 12)
      expect(op.operand_values).to eq(["Helvetica", 12])
      expect(op).to be_frozen
    end

    it "exposes a matrix passed as scale through both readers" do
      matrix = [12, 0, 0, 10, 0, 0]
      op = described_class::Selectfont.new(name: "Helvetica", scale: matrix)

      expect(op.scale).to equal(matrix)
      expect(op.size).to equal(matrix)
    end

    it "requires exactly one scale operand" do
      expect { described_class::Selectfont.new(name: "Helvetica") }
        .to raise_error(ArgumentError)
      expect do
        described_class::Selectfont.new(name: "Helvetica", size: 12, scale: 10)
      end.to raise_error(ArgumentError)
    end

    it "keeps either a size or a transformation matrix as the scale" do
      [12, [12, 0, 0, 10, 0, 0]].each do |scale|
        stack.push("Helvetica").push(scale)
        op = described_class::Selectfont.from_operands(stack)
        expect(op.name).to eq("Helvetica")
        expect(op.scale).to eq(scale)
        expect(op.operand_values).to eq(["Helvetica", scale])
      end
    end
  end

  describe "::Definefont" do
    it "keeps the registration name and font dictionary" do
      font = { "FontType" => 3 }
      stack.push("Custom").push(font)
      op = described_class::Definefont.from_operands(stack)
      expect(op.name).to eq("Custom")
      expect(op.font).to equal(font)
      expect(op.operand_values).to eq(["Custom", font])
    end
  end

  describe "::Findresource" do
    it "keeps the key and category in source order" do
      stack.push("Identity-H").push("CMap")
      op = described_class::Findresource.from_operands(stack)
      expect(op.name).to eq("Identity-H")
      expect(op.category).to eq("CMap")
      expect(op.operand_values).to eq(%w[Identity-H CMap])
    end
  end

  describe "::Defineresource" do
    it "keeps the instance between the key and category" do
      instance = { "CIDFontType" => 0 }
      stack.push("Face").push(instance).push("CIDFont")
      op = described_class::Defineresource.from_operands(stack)
      expect(op.name).to eq("Face")
      expect(op.instance).to equal(instance)
      expect(op.category).to eq("CIDFont")
      expect(op.operand_values).to eq(["Face", instance, "CIDFont"])
    end
  end

  describe "::Composefont" do
    it "retains independent names around executable array elements" do
      program = Eikogram::Postscript.parse(<<~PS)
        /Composite /Map [ /First boundChild /Second exch pop ] composefont
      PS
      op = program.body.last

      expect(op.direct_cid_fonts.map(&:value)).to eq(%w[First Second])
    end

    it "keeps the composite name, CMap and ordered CIDFont list" do
      children = %w[First Second]
      stack.push("Composite").push("Identity-H").push(children)
      op = described_class::Composefont.from_operands(stack)
      expect(op.name).to eq("Composite")
      expect(op.cmap).to eq("Identity-H")
      expect(op.cid_fonts).to equal(children)
      expect(op.operand_values).to eq(["Composite", "Identity-H", children])
    end
  end

  {
    Selectfont: [2, 0], Definefont: [2, 1], Findresource: [2, 1],
    Defineresource: [3, 1], Composefont: [3, 1]
  }.each do |name, (consumes, produces)|
    it "registers #{name} with its stack effect" do
      klass = described_class.const_get(name)
      keyword = name.to_s.downcase
      expect(Eikogram::Postscript::Model::Operators[keyword]).to eq(klass)
      expect([klass.consumes, klass.produces]).to eq([consumes, produces])
      stack.push(:previous)
      consumes.times { stack.push(:operand) }
      expect(klass.from_operands(stack)).to be_frozen
      expect(stack.to_a).to eq([:previous])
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
