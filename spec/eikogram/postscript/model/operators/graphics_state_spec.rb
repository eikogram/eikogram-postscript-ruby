# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Model::Operators::GraphicsState do
  let(:stack) { Eikogram::Postscript::Source::OperandStack.new }

  describe "::Gsave / ::Grestore / ::Grestoreall" do
    it "are zero-arity" do
      expect(described_class::Gsave.consumes).to eq(0)
      expect(described_class::Grestore.consumes).to eq(0)
      expect(described_class::Grestoreall.consumes).to eq(0)
    end
  end

  describe "::Setlinewidth" do
    it "pops one number" do
      stack.push(2.5)
      op = described_class::Setlinewidth.from_operands(stack)
      expect(op.width).to eq(2.5)
    end
  end

  describe "::Setlinecap" do
    it "coerces to integer cap code" do
      stack.push(1.0)
      op = described_class::Setlinecap.from_operands(stack)
      expect(op.cap_code).to eq(1)
    end
  end

  describe "::Setlinejoin" do
    it "coerces to integer join code" do
      stack.push(2)
      op = described_class::Setlinejoin.from_operands(stack)
      expect(op.join_code).to eq(2)
    end
  end

  describe "::Setdash" do
    it "pops offset then pattern (an array)" do
      stack.push([5.0, 3.0])
      stack.push(1.0)
      op = described_class::Setdash.from_operands(stack)
      expect(op.pattern).to eq([5.0, 3.0])
      expect(op.offset).to eq(1.0)
    end
  end

  describe "Level 2/3 operators" do
    it "models clipsave and cliprestore as zero-arity" do
      %w[clipsave cliprestore].each do |keyword|
        klass = Eikogram::Postscript::Model::Operators[keyword]
        expect(klass).not_to be_nil
        expect([klass.consumes, klass.produces]).to eq([0, 0])
      end
    end

    {
      "setstrokeadjust" => :enabled,
      "setoverprint" => :enabled,
      "setgstate" => :gstate,
    }.each do |keyword, reader|
      it "#{keyword} pops one operand and has arity 1 -> 0" do
        klass = Eikogram::Postscript::Model::Operators[keyword]
        stack.push(:below)
        stack.push(true)
        op = klass.from_operands(stack)

        expect(op.public_send(reader)).to be(true)
        expect(op.operand_values).to eq([true])
        expect([klass.consumes, klass.produces]).to eq([1, 0])
        expect(stack.length).to eq(1)
      end
    end

    it "setsmoothness pops one number" do
      stack.push(0.5)
      op = described_class::Setsmoothness.from_operands(stack)

      expect(op.flatness).to eq(0.5)
      expect(described_class::Setsmoothness.consumes).to eq(1)
    end

    it "gstate takes nothing and produces one value" do
      expect([described_class::Gstate.consumes,
              described_class::Gstate.produces]).to eq([0, 1])
    end

    it "currentgstate pops the gstate and produces one value" do
      stack.push(:gs)
      op = described_class::Currentgstate.from_operands(stack)

      expect(op.gstate).to eq(:gs)
      expect([described_class::Currentgstate.consumes,
              described_class::Currentgstate.produces]).to eq([1, 1])
    end

    it "parses each keyword as a typed operator, not UnknownOperator" do
      source = "clipsave cliprestore true setstrokeadjust false setoverprint " \
               "0.5 setsmoothness gstate setgstate gstate currentgstate"
      keywords = Eikogram::Postscript.parse(source).body
        .grep(Eikogram::Postscript::Model::Operator)
        .map(&:keyword) - %w[true false]

      expect(keywords).to eq(%w[clipsave cliprestore setstrokeadjust
                                setoverprint setsmoothness gstate setgstate
                                gstate currentgstate])
    end
  end
end
