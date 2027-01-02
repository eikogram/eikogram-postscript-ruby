# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Ps::Model::Operators::Painting do
  %i[Stroke Fill Eofill Clip Eoclip].each do |op|
    describe "::#{op}" do
      it "is zero-arity (consumes nothing, produces nothing)" do
        klass = described_class.const_get(op)
        expect(klass.consumes).to eq(0)
        expect(klass.produces).to eq(0)
      end

      it "registers under the lowercase keyword" do
        klass = described_class.const_get(op)
        operators = Eikogram::Ps::Model::Operators
        expect(operators[op.to_s.downcase]).to be(klass)
      end
    end
  end

  describe "Level 2 rect operators" do
    let(:stack) { Eikogram::Ps::Source::OperandStack.new }
    let(:lit) { Eikogram::Ps::Model::Literals }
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
      "rectfill" => Eikogram::Ps::Model::Operators::Painting::Rectfill,
      "rectstroke" =>
        Eikogram::Ps::Model::Operators::Painting::Rectstroke,
      "rectclip" => Eikogram::Ps::Model::Operators::Path::Rectclip,
    }

    operators.each do |keyword, klass|
      describe keyword do
        it "registers with a Level 2 vocabulary entry and variable arity" do
          expect(Eikogram::Ps::Model::Operators[keyword]).to be(klass)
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
        Eikogram::Ps::Model::Operators::Painting::Rectstroke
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
      rectfill = Eikogram::Ps::Model::Operators::Painting::Rectfill
      op = rectfill.from_operands(stack)
      expect(op.operand).to be(matrix)
    end

    def push_numbers(*numbers)
      numbers.each { |n| stack.push(lit::Number.new(n)) }
    end
  end

  describe "Level 2 user-path and insideness operators" do
    let(:stack) { Eikogram::Ps::Source::OperandStack.new }
    let(:userpath) do
      lit::ArrayLiteral.new([lit::Number.new(0), lit::Number.new(0),
                             lit::Name.new("moveto")])
    end
    let(:other_path) do
      lit::ArrayLiteral.new([lit::Number.new(1), lit::Name.new("lineto")])
    end
    let(:matrix) do
      lit::ArrayLiteral.new([1, 0, 0, 1, 0, 0].map { |n| lit::Number.new(n) })
    end

    def lit = Eikogram::Ps::Model::Literals
    def operators = Eikogram::Ps::Model::Operators

    def push_numbers(*numbers)
      numbers.each { |n| stack.push(lit::Number.new(n)) }
    end

    {
      "ufill" => [:Ufill, 1, 0], "ueofill" => [:Ueofill, 1, 0],
      "ustroke" => [:Ustroke, nil, 0], "ustrokepath" => [:Ustrokepath, nil, 0],
      "infill" => [:Infill, nil, 1], "ineofill" => [:Ineofill, nil, 1],
      "instroke" => [:Instroke, nil, 1], "inufill" => [:Inufill, nil, 1],
      "inueofill" => [:Inueofill, nil, 1],
      "inustroke" => [:Inustroke, nil, 1],
      "execform" => [:Execform, 1, 0]
    }.each do |keyword, (const, consumes, produces)|
      it "registers #{keyword} as a Level 2 operator with its arity" do
        klass = described_class.const_get(const)
        expect(operators[keyword]).to be(klass)
        expect(klass.consumes).to eq(consumes)
        expect(klass.produces).to eq(produces)
        expect(klass.language_level).to eq(2)
      end
    end

    %w[ufill ueofill].each do |keyword|
      it "pops one user path for #{keyword} and never a matrix" do
        stack.push(userpath)
        op = operators[keyword].from_operands(stack)
        expect(op.userpath).to be(userpath)
        expect(op.matrix).to be_nil
        expect(op.operand_values).to eq([userpath])
        expect(op).to be_frozen
        expect(stack).to be_empty
      end
    end

    matrix_expressions = [
      "matrix identmatrix",
      "matrix defaultmatrix",
      "[1 0 0 1 5 7] matrix invertmatrix",
      "[1 0 0 1 5 7] [2 0 0 2 0 0] matrix concatmatrix",
    ]
    %w[ustroke ustrokepath].each do |keyword|
      matrix_expressions.each do |expression|
        it "binds #{expression} above the user path for #{keyword}" do
          source = "42 false upath #{expression} #{keyword} setgray"
          program = Eikogram::Ps.parse(source)
          op = program.body[-2]

          expect(op.userpath.operator_keyword).to eq("upath")
          expect(op.matrix.operator_keyword).to eq(expression.split.last)
          expect(program.body.last.gray).to eq(42)
        end
      end
    end

    matrix_expressions.each do |expression|
      it "keeps the point below the path and #{expression} for inustroke" do
        source = "3 4 false upath #{expression} inustroke"
        op = Eikogram::Ps.parse(source).body.last

        expect(op.point).to eq([3.0, 4.0])
        expect(op.userpath.operator_keyword).to eq("upath")
        expect(op.matrix.operator_keyword).to eq(expression.split.last)
      end

      it "keeps the probe below the path and #{expression} for inustroke" do
        source = "[] false upath #{expression} inustroke"
        program = Eikogram::Ps.parse(source)
        op = program.body.last

        expect(op.probe).to be(program.body.first)
        expect(op.userpath.operator_keyword).to eq("upath")
        expect(op.matrix.operator_keyword).to eq(expression.split.last)
      end
    end

    %w[ustroke ustrokepath].each do |keyword|
      it "keeps a calculated matrix above the path for #{keyword}" do
        source = "42 false upath [1 0 0 1 2 3 add 0] #{keyword} setgray"
        program = Eikogram::Ps.parse(source)
        op = program.body.grep(operators[keyword]).first
        expect(op.matrix).to be(program.body.grep(lit::ArrayLiteral).first)
        expect(op.matrix[6]).to be_a(operators["add"])
        expect(op.userpath.operator_keyword).to eq("upath")
        expect(program.body.last.gray).to eq(42)
      end

      it "keeps the computed path below a literal matrix for #{keyword}" do
        op = Eikogram::Ps.parse(
          "false upath [1 0 0 1 0 0] #{keyword}",
        ).body.last
        expect(op.userpath.operator_keyword).to eq("upath")
        expect(op.matrix).to be_a(lit::ArrayLiteral)
      end

      it "keeps the matrix operator result for #{keyword}" do
        source = "[0 0 /moveto] matrix #{keyword}"
        op = Eikogram::Ps.parse(source).body.last
        expect(op.userpath).to be_a(lit::ArrayLiteral)
        expect(op.matrix.operator_keyword).to eq("matrix")
      end

      it "pops a user path for #{keyword}" do
        stack.push(userpath)
        op = operators[keyword].from_operands(stack)
        expect(op.userpath).to be(userpath)
        expect(op.matrix).to be_nil
      end

      it "pops an optional matrix above the user path for #{keyword}" do
        stack.push(userpath).push(matrix)
        op = operators[keyword].from_operands(stack)
        expect(op.userpath).to be(userpath)
        expect(op.matrix).to be(matrix)
        expect(op.operand_values).to eq([userpath, matrix])
        expect(stack).to be_empty
      end
    end

    %w[infill ineofill instroke].each do |keyword|
      it "uses upath as the sole operand of #{keyword}" do
        source = "42 false upath #{keyword} pop setgray"
        program = Eikogram::Ps.parse(source)
        op = program.body.grep(operators[keyword]).first
        expect(op).not_to be_point_form
        expect(op.userpath.operator_keyword).to eq("upath")
        expect(program.body.last.gray).to eq(42)
      end

      it "reads the x y form of #{keyword}" do
        push_numbers(3, 4)
        op = operators[keyword].from_operands(stack)
        expect([op.x, op.y]).to eq([3.0, 4.0])
        expect(op).to be_point_form
        expect(op.operand_values).to eq([3.0, 4.0])
      end

      it "reads the user-path form of #{keyword}" do
        push_numbers(9)
        stack.push(userpath)
        op = operators[keyword].from_operands(stack)
        expect(op.userpath).to be(userpath)
        expect(op).not_to be_point_form
        expect(op.operand_values).to eq([userpath])
        expect(stack.length).to eq(1)
      end
    end

    %w[inufill inueofill inustroke].each do |keyword|
      it "preserves the operand below a computed probe for #{keyword}" do
        source = "42 false upath true upath #{keyword} pop setgray"
        program = Eikogram::Ps.parse(source)
        op = program.body.grep(operators[keyword]).first
        expect(op).not_to be_point_form
        expect(op.probe.operator_keyword).to eq("upath")
        expect(op.userpath.operator_keyword).to eq("upath")
        expect(program.body.last.gray).to eq(42)
      end

      it "reads x y userpath for #{keyword}" do
        push_numbers(3, 4)
        stack.push(userpath)
        op = operators[keyword].from_operands(stack)
        expect([op.x, op.y]).to eq([3.0, 4.0])
        expect(op.userpath).to be(userpath)
        expect(op.probe).to be_nil
        expect(op).to be_point_form
        expect(op.operand_values).to eq([3.0, 4.0, userpath])
        expect(stack).to be_empty
      end

      it "reads userpath1 userpath2 for #{keyword}" do
        stack.push(other_path).push(userpath)
        op = operators[keyword].from_operands(stack)
        expect(op.probe).to be(other_path)
        expect(op.userpath).to be(userpath)
        expect(op).not_to be_point_form
        expect(op.operand_values).to eq([other_path, userpath])
        expect(stack).to be_empty
      end
    end

    it "keeps a six-number second path in the two-path form of inustroke" do
      source = "[0 0 10 10] [1 2 3 4 5 6] inustroke"
      program = Eikogram::Ps.parse(source)
      probe, userpath, op = program.body
      expect(op.operand_values).to eq([probe, userpath])
      expect(op.probe).to be(probe)
      expect(op.userpath).to be(userpath)
      expect(op.point).to be_nil
      expect(op.matrix).to be_nil
    end

    it "keeps point coordinates below a path and calculated matrix" do
      source = "3 4 false upath [1 0 0 1 2 3 add 0] inustroke"
      op = Eikogram::Ps.parse(source).body.last
      expect(op.point).to eq([3, 4])
      expect(op.userpath.operator_keyword).to eq("upath")
      expect(op.matrix[6]).to be_a(operators["add"])
    end

    it "keeps both paths below a matrix with chained calculations" do
      source = "[] false upath [1 0 0 1 2 3 add 4 mul neg 0] inustroke"
      program = Eikogram::Ps.parse(source)
      op = program.body.last
      expect(op.probe).to be(program.body.first)
      expect(op.userpath.operator_keyword).to eq("upath")
      expect(op.matrix[8]).to be_a(operators["mul"])
      expect(op.matrix[9]).to be_a(operators["neg"])
    end

    it "rejects a matrix calculation that needs operands outside the array" do
      source = "false upath [1 add 0 0 1 0 0 0] ustroke"
      op = Eikogram::Ps.parse(source).body.last
      expect(op.matrix).to be_nil
      expect(op.userpath).to be_a(lit::ArrayLiteral)
    end

    it "keeps a six-token path with fewer than six numeric results" do
      source = "false upath [1 0 0 1 2 add] ustroke"
      op = Eikogram::Ps.parse(source).body.last
      expect(op.matrix).to be_nil
      expect(op.userpath).to be_a(lit::ArrayLiteral)
    end

    it "recognizes a computed path and matrix after point coordinates" do
      source = "3 4 false upath matrix inustroke"
      op = Eikogram::Ps.parse(source).body.last
      expect(op.point).to eq([3, 4])
      expect(op.userpath.operator_keyword).to eq("upath")
      expect(op.matrix.operator_keyword).to eq("matrix")
    end

    it "reads the optional matrix of inustroke in both forms" do
      push_numbers(3, 4)
      stack.push(userpath).push(matrix)
      op = operators["inustroke"].from_operands(stack)
      expect(op.matrix).to be(matrix)
      expect(op.userpath).to be(userpath)
      expect(op.operand_values).to eq([3.0, 4.0, userpath, matrix])

      stack.push(other_path).push(userpath).push(matrix)
      op = operators["inustroke"].from_operands(stack)
      expect(op.matrix).to be(matrix)
      expect(op.probe).to be(other_path)
      expect(stack).to be_empty
    end

    it "does not take a matrix for inufill" do
      stack.push(other_path).push(userpath).push(matrix)
      op = operators["inufill"].from_operands(stack)
      expect(op.userpath).to be(matrix)
      expect(op.matrix).to be_nil
    end

    it "pops the form for execform" do
      form = lit::Dictionary.new
      push_numbers(7)
      stack.push(form)
      op = described_class::Execform.from_operands(stack)
      expect(op.form).to be(form)
      expect(op.operand_values).to eq([form])
      expect(stack.length).to eq(1)
    end

    it "parses the operators as typed classes, not UnknownOperator" do
      source = "[0 0 /moveto 10 10 /lineto] ufill " \
               "5 5 infill " \
               "3 4 [0 0 /moveto] [1 0 0 1 0 0] inustroke"
      program = Eikogram::Ps.parse("#{source} showpage")
      expect(program.unknown_operators).to be_empty
      expect(program.body.grep(described_class::Ufill)).not_to be_empty
      expect(program.body.grep(described_class::Infill)).not_to be_empty
    end
  end
end
