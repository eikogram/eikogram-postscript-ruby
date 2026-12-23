# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Model::Operators::Path do
  let(:stack) { Eikogram::Postscript::Source::OperandStack.new }

  describe "::Moveto" do
    it "pops y first then x" do
      stack.push(10)  # x
      stack.push(20)  # y (top)
      op = described_class::Moveto.from_operands(stack)
      expect(op.x).to eq(10)
      expect(op.y).to eq(20)
    end
  end

  describe "::Lineto" do
    it "has same shape as Moveto" do
      stack.push(5)
      stack.push(7)
      op = described_class::Lineto.from_operands(stack)
      expect(op.x).to eq(5)
      expect(op.y).to eq(7)
    end
  end

  describe "::Rmoveto / ::Rlineto" do
    it "exposes dx/dy" do
      stack.push(3)
      stack.push(4)
      op = described_class::Rmoveto.from_operands(stack)
      expect(op.dx).to eq(3)
      expect(op.dy).to eq(4)
    end
  end

  describe "::Curveto" do
    it "pops 6 operands in reverse source order" do
      # x1 y1
      stack.push(1)
      stack.push(2)
      # x2 y2
      stack.push(3)
      stack.push(4)
      # x3 y3 (top)
      stack.push(5)
      stack.push(6)
      op = described_class::Curveto.from_operands(stack)
      expect([op.x1, op.y1]).to eq([1, 2])
      expect([op.x2, op.y2]).to eq([3, 4])
      expect([op.x3, op.y3]).to eq([5, 6])
    end
  end

  describe "::Arc" do
    it "pops angle2, angle1, radius, y, x in that order" do
      # x y
      stack.push(50)
      stack.push(50)
      # radius
      stack.push(25)
      # angle1 angle2 (top)
      stack.push(0)
      stack.push(360)
      op = described_class::Arc.from_operands(stack)
      expect(op.x).to eq(50)
      expect(op.y).to eq(50)
      expect(op.radius).to eq(25)
      expect(op.angle1).to eq(0)
      expect(op.angle2).to eq(360)
    end
  end

  describe "::Newpath / ::Closepath" do
    it "are zero-arity" do
      expect(described_class::Newpath.consumes).to eq(0)
      expect(described_class::Closepath.consumes).to eq(0)
    end
  end

  describe "::Currentpoint" do
    it "is zero-arity (consumes nothing)" do
      expect(described_class::Currentpoint.consumes).to eq(0)
    end
  end

  describe "::Arct" do
    it "pops r, y2, x2, y1, x1 in operand order" do
      [1.0, 2.0, 3.0, 4.0, 5.0].each { |v| stack.push(v) }
      op = described_class::Arct.from_operands(stack)

      expect([op.x1, op.y1, op.x2, op.y2, op.radius])
        .to eq([1.0, 2.0, 3.0, 4.0, 5.0])
      expect(op.operand_values).to eq([1.0, 2.0, 3.0, 4.0, 5.0])
      expect(described_class::Arct.consumes).to eq(5)
    end
  end

  describe "::Setbbox" do
    it "pops ury, urx, lly, llx in operand order" do
      [10.0, 20.0, 30.0, 40.0].each { |v| stack.push(v) }
      op = described_class::Setbbox.from_operands(stack)

      expect([op.llx, op.lly, op.urx, op.ury]).to eq([10.0, 20.0, 30.0, 40.0])
      expect(described_class::Setbbox.consumes).to eq(4)
    end
  end

  describe "::Uappend / ::Upath / ::Ucache" do
    it "uappend pops one userpath operand" do
      stack.push(:below)
      stack.push(:userpath)
      op = described_class::Uappend.from_operands(stack)

      expect(op.userpath).to eq(:userpath)
      expect(stack.length).to eq(1)
      expect(described_class::Uappend.consumes).to eq(1)
    end

    it "upath pops a bool and produces a userpath" do
      stack.push(true)
      op = described_class::Upath.from_operands(stack)

      expect(op.with_ucache).to be(true)
      expect([described_class::Upath.consumes,
              described_class::Upath.produces]).to eq([1, 1])
    end

    it "ucache is zero-arity" do
      expect([described_class::Ucache.consumes,
              described_class::Ucache.produces]).to eq([0, 0])
    end
  end

  describe "Level 2 path keywords in source" do
    it "parse as typed operators, not UnknownOperator" do
      source = "1 2 3 4 5 arct 0 0 9 9 setbbox ucache true upath uappend"
      keywords = Eikogram::Postscript.parse(source).body
        .grep(Eikogram::Postscript::Model::Operator)
        .map(&:keyword) - %w[true false]

      expect(keywords).to eq(%w[arct setbbox ucache upath uappend])
    end
  end

  describe "::Rectclip" do
    it "parses from source as a typed operator, not UnknownOperator" do
      program = Eikogram::Postscript.parse("0 0 10 20 rectclip")
      op = program.body.find do |s|
        s.respond_to?(:keyword) && s.keyword == "rectclip"
      end
      expect(op).to be_a(described_class::Rectclip)
      expect([op.x, op.y, op.width, op.height]).to eq([0.0, 0.0, 10.0, 20.0])
    end
  end
end
