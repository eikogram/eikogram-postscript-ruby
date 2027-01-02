# frozen_string_literal: true

require "spec_helper"

# rubocop:disable-next RSpec/SpecFilePathFormat
RSpec.describe Eikogram::Ps::Model::Operators do
  graphics = described_class::GraphicsState
  matrices = described_class::Transformations
  device = described_class::Device

  # Category, language level, stack inputs and outputs, canonical source.
  [
    [graphics, 2, 0, 4, "currentcmykcolor"],
    [graphics, 1, 0, 2, "currentdash"],
    [graphics, 1, 0, 1, "currentgray"],
    [graphics, 2, 1, 1, "gstate\ncurrentgstate"],
    [graphics, 1, 0, 3, "currenthsbcolor"],
    [graphics, 1, 0, 1, "currentlinecap"],
    [graphics, 1, 0, 1, "currentlinejoin"],
    [graphics, 1, 0, 1, "currentlinewidth"],
    [graphics, 1, 0, 1, "currentmiterlimit"],
    [graphics, 1, 0, 3, "currentrgbcolor"],
    [graphics, 2, 0, 1, "gstate"],
    [graphics, 2, 1, 0, "gstate\nsetgstate"],
    [graphics, 2, 1, 0, "<<\n/HalftoneType 1\n>>\nsethalftone"],
    [graphics, 3, 1, 0, "0.5\nsetsmoothness"],
    [matrices, 1, 3, 1, "[ 1 0 0 1 5 7 ]\n[ 2 0 0 2 0 0 ]\n" \
                        "matrix\nconcatmatrix"],
    [matrices, 1, 1, 1, "matrix\ndefaultmatrix"],
    [matrices, 1, 1, 1, "matrix\nidentmatrix"],
    [matrices, 1, 0, 0, "initmatrix"],
    [matrices, 1, 2, 1, "[ 2 0 0 2 0 0 ]\nmatrix\ninvertmatrix"],
    [device, 2, 0, 1, "currentpagedevice"],
    [device, 2, 1, 0, "<<\n/PageSize [ 612 792 ]\n>>\nsetpagedevice"],
  ].each do |category, level, consumes, produces, body|
    it "models #{body.lines.last} at level #{level} and preserves its bytes" do
      klass = category.const_get(body.lines.last.capitalize)
      source = "%!PS-Adobe-3.0\n%%Creator: Eikogram::Ps\n%%LanguageLevel: 3\n" \
               "%%EndComments\n#{body}\nshowpage\n%%EOF\n"
      program = Eikogram::Ps.parse(source)
      operator = program.body[-2]

      expect(operator).to be_an_instance_of(klass)
      expect(operator.language_level).to eq(level)
      expect(klass).to have_attributes(consumes: consumes, produces: produces)
      expect(Eikogram::Ps.serialize(program)).to eq(source)
    end
  end

  {
    "concatmatrix" => %i[first second result],
    "invertmatrix" => %i[first result],
  }.each do |keyword, operands|
    it "keeps the #{keyword} destination after its input matrices" do
      stack = Eikogram::Ps::Source::OperandStack.new
      stack << :below
      operands.each { |operand| stack << operand }

      operator = described_class[keyword].from_operands(stack)
      expect(operator.operand_values).to eq(operands)
      expect(stack.to_a).to eq([:below])
    end
  end
end
