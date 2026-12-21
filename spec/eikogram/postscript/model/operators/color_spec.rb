# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Model::Operators::Color do
  let(:stack) { Eikogram::Postscript::Source::OperandStack.new }

  describe "::Setcolorspace" do
    it "pops only the color space and exposes its model" do
      expect(described_class::Setcolorspace.consumes).to eq(1)
      stack.push(42)
      name = Eikogram::Postscript::Model::Literals::Name.new("DeviceRGB",
                                                             literal: true)
      stack.push(name)
      op = described_class::Setcolorspace.from_operands(stack)
      expect(op.colorspace.family).to eq("DeviceRGB")
      expect(op.colorspace.components).to eq(3)
      expect(op.operand_values).to eq([name])
      expect(stack.to_a).to eq([42])
      expect(op).to be_frozen
    end

    it "reads four components from DeviceCMYK" do
      op = Eikogram::Postscript.parse("/DeviceCMYK setcolorspace").body.last
      expect(op.space).to be_a(Eikogram::Postscript::ColorSpace)
      expect(op.space.components).to eq(4)
    end

    it "reads the base and hival from Indexed" do
      source = "[/Indexed /DeviceRGB 255 <ffffff>] setcolorspace"
      space = Eikogram::Postscript.parse(source).body.last.space
      expect(space.family).to eq("Indexed")
      expect(space.base.family).to eq("DeviceRGB")
      expect(space.hival).to eq(255)
    end

    it "reads a string colorant in Separation" do
      source = "[/Separation (Spot) /DeviceCMYK {dup 0 0 3 -1 roll}] " \
               "setcolorspace"
      space = Eikogram::Postscript.parse(source).body.last.space
      expect(space).to have_attributes(
        family: "Separation", colorants: ["Spot"], components: 1,
      )
      expect(space.alternate.family).to eq("DeviceCMYK")
      expect(space.tint_transform).to be_a(Eikogram::Postscript::Model::Literals::Procedure)
    end

    it "reads string colorants in DeviceN" do
      source = "[/DeviceN [(Cyan) (Spot)] /DeviceCMYK {pop pop 0 0 0 0}] " \
               "setcolorspace"
      space = Eikogram::Postscript.parse(source).body.last.space
      expect(space).to have_attributes(
        family: "DeviceN", colorants: %w[Cyan Spot], components: 2,
      )
      expect(space.alternate.family).to eq("DeviceCMYK")
      expect(space.tint_transform).to be_a(Eikogram::Postscript::Model::Literals::Procedure)
    end

    it "parses a Separation and preserves its operands through serialization" do
      source = "[/Separation /Spot /DeviceCMYK {0 exch 0 0}] " \
               "setcolorspace showpage"
      program = Eikogram::Postscript.parse(source)
      op = program.body[-2]
      expect(op).to be_a(described_class::Setcolorspace)
      expect(op.colorspace.colorants).to eq(["Spot"])
      expect(op.colorspace.tint_transform).to equal(program.body.first[3])
      output = Eikogram::Postscript.serialize(program)
      reparsed = Eikogram::Postscript.parse(output)
      expect(reparsed.body[-2].colorspace).to have_attributes(
        family: "Separation", colorants: ["Spot"], components: 1,
      )
      expect(Eikogram::Postscript.serialize(reparsed)).to eq(output)
      expect(reparsed.body.length).to eq(program.body.length)
    end

    it "accepts a ColorSpace value when constructing an operator" do
      name = Eikogram::Postscript::Model::Literals::Name.new("DeviceGray",
                                                             literal: true)
      color_space = Eikogram::Postscript::ColorSpace.from_literal(name)
      op = described_class::Setcolorspace.new(space: color_space)
      expect(op.colorspace).to eq(color_space)
      expect(op.operand).to equal(name)
    end

    it "keeps unresolved operands during parsing" do
      program = Eikogram::Postscript.parse("/CustomSpace setcolorspace")
      op = program.body.last
      expect(op).to be_a(described_class::Setcolorspace)
      expect(op.operand).to equal(program.body.first)
      expect do
        op.colorspace
      end.to raise_error(ArgumentError, /unsupported color space/)
      output = Eikogram::Postscript.serialize(program)
      expect(output).to include("/CustomSpace\nsetcolorspace")
    end

    it "keeps a computed operand when the color space is unavailable" do
      op = described_class::Setcolorspace.from_operands(stack)
      expect(op.operand).to be_a(Eikogram::Postscript::Model::Computed)
      expect { op.colorspace }.to raise_error(ArgumentError, /must be a Name/)
    end
  end

  describe "::Setcolor" do
    it "leaves all component literals before the operator" do
      body = Eikogram::Postscript.parse("1 0 0 setcolor").body
      expect(body[0...-1].map(&:value)).to eq([1, 0, 0])
      expect(body.last).to be_a(described_class::Setcolor)
      expect(body.last.operand_values).to eq([])
      expect(described_class::Setcolor.consumes).to be_nil
    end

    it "does not pop from the parse stack" do
      stack.push(1).push(0).push(0)
      described_class::Setcolor.from_operands(stack)
      expect(stack.to_a).to eq([1, 0, 0])
    end
  end

  describe "::Setpattern" do
    it "pops only the pattern operand" do
      pattern = Eikogram::Postscript::Model::Literals::Dictionary.new
      stack.push(0.5).push(pattern)
      op = described_class::Setpattern.from_operands(stack)
      expect(described_class::Setpattern.consumes).to be_nil
      expect(op.operand_values).to eq([pattern])
      expect(stack.to_a).to eq([0.5])
    end
  end

  describe "::Shfill" do
    it "pops only the shading dictionary" do
      shading = Eikogram::Postscript::Model::Literals::Dictionary.new
      stack.push(42).push(shading)
      op = described_class::Shfill.from_operands(stack)

      expect(described_class::Shfill.consumes).to eq(1)
      expect(described_class::Shfill.produces).to eq(0)
      expect(op.shading).to equal(shading)
      expect(op.operand_values).to eq([shading])
      expect(stack.to_a).to eq([42])
      expect(op).to be_frozen
    end

    it "parses a registered Level 3 operator with its shading operand" do
      program = Eikogram::Postscript.parse("<< /ShadingType 2 >> shfill")
      shading, op = program.body

      expect(op).to be_a(described_class::Shfill)
      expect(op.shading).to equal(shading)
      expect(op.visit_name).to eq("shfill")
      expect(op.language_level).to eq(3)
      expect(program.unknown_operators).to be_empty
    end
  end

  [
    "/DeviceRGB setcolorspace",
    "[/Indexed /DeviceRGB 1 <FF000000FF00>] setcolorspace",
    "1 0 0 setcolor",
    "1 0 0 << /PaintType 2 >> setpattern",
    "<< /ShadingType 2 /Coords [0 0 100 0] >> shfill",
  ].each do |source|
    it "preserves every operand when round-tripping #{source}" do
      program = Eikogram::Postscript.parse("#{source} showpage")
      serialized = Eikogram::Postscript.serialize(program)
      reparsed = Eikogram::Postscript.parse(serialized)

      expect(Marshal.dump(reparsed.body)).to eq(Marshal.dump(program.body))
      expect(Eikogram::Postscript.serialize(reparsed)).to eq(serialized)
    end
  end

  describe "::Setgray" do
    it "pops the gray level" do
      stack.push(0.5)
      op = described_class::Setgray.from_operands(stack)
      expect(op.gray).to eq(0.5)
    end
  end

  describe "::Setrgbcolor" do
    it "pops blue, green, red in that order" do
      stack.push(0.1)  # r
      stack.push(0.2)  # g
      stack.push(0.3)  # b (top)
      op = described_class::Setrgbcolor.from_operands(stack)
      expect(op.red).to eq(0.1)
      expect(op.green).to eq(0.2)
      expect(op.blue).to eq(0.3)
    end
  end

  describe "::Setcmykcolor" do
    it "pops key, yellow, magenta, cyan in that order" do
      stack.push(0.1)
      stack.push(0.2)
      stack.push(0.3)
      stack.push(0.4)
      op = described_class::Setcmykcolor.from_operands(stack)
      expect(op.cyan).to eq(0.1)
      expect(op.magenta).to eq(0.2)
      expect(op.yellow).to eq(0.3)
      expect(op.key).to eq(0.4)
      expect(op.operand_values).to eq([0.1, 0.2, 0.3, 0.4])
    end
  end

  describe "::Sethsbcolor" do
    it "pops brightness, saturation, hue in that order" do
      stack.push(0.1)
      stack.push(0.2)
      stack.push(0.3)
      op = described_class::Sethsbcolor.from_operands(stack)
      expect(op.hue).to eq(0.1)
      expect(op.saturation).to eq(0.2)
      expect(op.brightness).to eq(0.3)
      expect(op.operand_values).to eq([0.1, 0.2, 0.3])
    end
  end
end
