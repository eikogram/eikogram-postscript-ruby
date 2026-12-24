# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Model::Operators::Font do
  let(:stack) { Eikogram::Postscript::Source::OperandStack.new }

  describe "::Findfont" do
    it "pops the font name, produces 1" do
      stack.push("Helvetica")
      op = described_class::Findfont.from_operands(stack)
      expect(op.name).to eq("Helvetica")
      expect(described_class::Findfont.produces).to eq(1)
    end
  end

  describe "::Selectfont" do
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
    it "takes the exchanged descendant off the stack before the CMap" do
      program = Eikogram::Postscript.parse(<<~PS)
        /Outer /Comp /Identity-H /CIDA /CIDFont findresource [exch] composefont
        pop findfont
      PS
      op = program.body[-3]

      expect(op.name.value).to eq("Comp")
      expect(op.cmap.value).to eq("Identity-H")
      expect(op.cid_fonts.elements.map(&:keyword)).to eq(["exch"])
      expect(program.body.last.name.value).to eq("Outer")
    end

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
