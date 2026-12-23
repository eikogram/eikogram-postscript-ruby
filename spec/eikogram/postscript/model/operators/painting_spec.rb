# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Model::Operators::Painting do
  %i[Stroke Fill Eofill Clip Eoclip].each do |op|
    describe "::#{op}" do
      it "is zero-arity (consumes nothing, produces nothing)" do
        klass = described_class.const_get(op)
        expect(klass.consumes).to eq(0)
        expect(klass.produces).to eq(0)
      end

      it "registers under the lowercase keyword" do
        klass = described_class.const_get(op)
        operators = Eikogram::Postscript::Model::Operators
        expect(operators[op.to_s.downcase]).to be(klass)
      end
    end
  end

  describe "Level 2 rect operators" do
    let(:stack) { Eikogram::Postscript::Source::OperandStack.new }
    let(:lit) { Eikogram::Postscript::Model::Literals }
    let(:array) do
      lit::ArrayLiteral.new([0, 0, 5, 6].map do |n|
        lit::Number.new(n)
      end)
    end
    let(:matrix) do
      lit::ArrayLiteral.new([1, 0, 0, 1, 0, 0].map do |n|
        lit::Number.new(n)
      end)
    end

    operators = {
      "rectfill" => Eikogram::Postscript::Model::Operators::Painting::Rectfill,
      "rectstroke" =>
        Eikogram::Postscript::Model::Operators::Painting::Rectstroke,
      "rectclip" => Eikogram::Postscript::Model::Operators::Path::Rectclip,
    }

    operators.each do |keyword, klass|
      describe keyword do
        it "registers with a Level 2 vocabulary entry and variable arity" do
          expect(Eikogram::Postscript::Model::Operators[keyword]).to be(klass)
          expect(klass.consumes).to be_nil
          expect(klass.language_level).to eq(2)
        end

        it "reads the 4-number form" do
          push_numbers(1, 2, 30, 40)
          op = klass.from_operands(stack)
          expect([op.x, op.y, op.width,
                  op.height]).to eq([1.0, 2.0, 30.0, 40.0])
          expect(op).to be_numeric_form
          expect(op.operand_values).to eq([1.0, 2.0, 30.0, 40.0])
          expect(stack).to be_empty
        end

        it "keeps the array operand" do
          stack.push(array)
          op = klass.from_operands(stack)
          expect(op.operand).to be(array)
          expect(op.x).to be_nil
          expect(op).not_to be_numeric_form
          expect(op.operand_values).to eq([array])
        end

        it "keeps a string operand" do
          str = lit::StringLiteral.new("abcd")
          stack.push(str)
          expect(klass.from_operands(stack).operand).to be(str)
        end
      end
    end

    describe "rectstroke matrix" do
      let(:klass) do
        Eikogram::Postscript::Model::Operators::Painting::Rectstroke
      end

      it "takes a matrix after four numbers" do
        push_numbers(1, 2, 3, 4)
        stack.push(matrix)
        op = klass.from_operands(stack)
        expect(op.matrix).to be(matrix)
        expect(op.width).to eq(3.0)
        expect(stack).to be_empty
      end

      it "takes a matrix after an array operand" do
        stack.push(array)
        stack.push(matrix)
        op = klass.from_operands(stack)
        expect(op.matrix).to be(matrix)
        expect(op.operand).to be(array)
      end

      it "keeps an array operand when only one number sits below it" do
        push_numbers(5)
        stack.push(array)
        op = klass.from_operands(stack)
        expect(op.operand).to be(array)
        expect(op.matrix).to be_nil
        expect(op).not_to be_numeric_form
        expect(op.operand_values).to eq([array])
        expect(stack.length).to eq(1)
      end

      it "treats a lone array as the operand, not a matrix" do
        stack.push(array)
        op = klass.from_operands(stack)
        expect(op.matrix).to be_nil
        expect(op.operand).to be(array)
      end
    end

    it "does not take a matrix for rectfill" do
      push_numbers(1, 2, 3, 4)
      stack.push(matrix)
      rectfill = Eikogram::Postscript::Model::Operators::Painting::Rectfill
      op = rectfill.from_operands(stack)
      expect(op.operand).to be(matrix)
    end

    def push_numbers(*numbers)
      numbers.each { |n| stack.push(lit::Number.new(n)) }
    end
  end
end
