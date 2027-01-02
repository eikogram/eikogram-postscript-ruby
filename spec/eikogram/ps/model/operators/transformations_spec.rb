# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Ps::Model::Operators::Transformations do
  let(:stack) { Eikogram::Ps::Source::OperandStack.new }

  matrices = ["", " [1 0 0 1 5 7]"]
  matrix_expressions = [
    "matrix defaultmatrix",
    "matrix identmatrix",
    "[1 0 0 1 5 7] matrix invertmatrix",
    "[1 0 0 1 5 7] [2 0 0 2 0 0] matrix concatmatrix",
  ]

  %w[transform itransform dtransform idtransform].each do |keyword|
    describe keyword do
      let(:operator_class) { described_class.const_get(keyword.capitalize) }

      matrix_expressions.each do |expression|
        it "keeps both coordinates and the result of #{expression}" do
          op = Eikogram::Ps.parse("10 20 #{expression} #{keyword}").body.last

          expect(op).to have_attributes(x: 10.0, y: 20.0)
          expect(op.matrix).to be_a(Eikogram::Ps::Model::Computed)
          expect(op.matrix.operator_keyword).to eq(expression.split.last)
        end
      end

      it "consumes two coordinates and a computed matrix and returns a pair" do
        matrix = Eikogram::Ps::Model::Computed.new(
          operator_keyword: "matrix",
        )
        stack << 42 << 1 << 2 << matrix
        op = operator_class.from_operands(stack)
        expect(op.operand_values).to eq([1, 2, matrix])
        expect(stack.to_a).to eq([42])
        expect(op.class.produces).to eq(2)
      end

      matrices.each do |matrix|
        it "preserves 1 2#{matrix} #{keyword} in the body, report and output" do
          program = Eikogram::Ps.parse("1 2#{matrix} #{keyword}")
          op = program.body.last
          expect(op).to be_a(operator_class)
          expect(op).to have_attributes(x: 1, y: 2)
          expect(op.matrix).to equal(matrix.empty? ? nil : program.body[2])
          expect(program.unknown_operators).to be_empty
          report = Eikogram::Ps::Capability::Report.call(
            program, target: "svg"
          )
          expect(report.entries.map(&:keyword)).to eq([keyword])
          output = Eikogram::Ps.serialize(program)
          expect(output.lines).to include("#{keyword}\n")
        end
      end
    end
  end

  describe "::Translate" do
    it "pops ty then tx" do
      stack.push(10)
      stack.push(20)
      op = described_class::Translate.from_operands(stack)
      expect(op.tx).to eq(10)
      expect(op.ty).to eq(20)
    end
  end

  describe "::Scale" do
    it "pops sy then sx" do
      stack.push(2)
      stack.push(3)
      op = described_class::Scale.from_operands(stack)
      expect(op.sx).to eq(2)
      expect(op.sy).to eq(3)
    end
  end

  describe "::Rotate" do
    it "pops one angle" do
      stack.push(45)
      op = described_class::Rotate.from_operands(stack)
      expect(op.angle).to eq(45)
    end
  end

  describe "::Concat" do
    it "pops a matrix (array of 6)" do
      stack.push([1, 0, 0, 1, 5, 7])
      op = described_class::Concat.from_operands(stack)
      expect(op.matrix).to eq([1, 0, 0, 1, 5, 7])
    end
  end

  describe "::Matrix" do
    it "produces 1 (the identity matrix as an array)" do
      expect(described_class::Matrix.produces).to eq(1)
      expect(described_class::Matrix.consumes).to eq(0)
    end
  end
end
