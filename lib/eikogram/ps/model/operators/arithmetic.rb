# frozen_string_literal: true

module Eikogram
  module Ps
    module Model
      module Operators
        module Arithmetic
          BINARY_DEFAULT = { consumes: 2, produces: 1 }.freeze
          UNARY_DEFAULT = { consumes: 1, produces: 1 }.freeze

          # Retain exact integer results for variable-arity consumers. A
          # numeric fallback for an unresolved operand is never a known zero.
          class IntegerBinary < Operator
            attr_reader :operand_a, :operand_b

            def self.from_operands(stack)
              right = Computed.integer(stack.peek)
              left = Computed.integer(stack.peek(1))
              result = calculate(left, right) if left && right
              b = stack.pop_number
              a = stack.pop_number
              new(operand_a: a, operand_b: b, result: result)
            end

            def initialize(operand_a:, operand_b:, result: nil)
              @operand_a = operand_a
              @operand_b = operand_b
              @result = result if result&.between?(-2**31, (2**31) - 1)
              freeze
            end

            def push_results(stack)
              push_integer_result(stack, @result)
            end
          end

          class Add < IntegerBinary
            register_as "add", **BINARY_DEFAULT
            def self.calculate(left, right) = left + right
          end

          class Sub < IntegerBinary
            register_as "sub", **BINARY_DEFAULT
            def self.calculate(left, right) = left - right
          end

          class Mul < IntegerBinary
            register_as "mul", **BINARY_DEFAULT
            def self.calculate(left, right) = left * right
          end

          class Div < Operator
            register_as "div", **BINARY_DEFAULT
            def self.from_operands(stack)
              b = stack.pop_number
              a = stack.pop_number
              new(operand_a: a, operand_b: b)
            end
            attr_reader :operand_a, :operand_b

            def initialize(operand_a:, operand_b:)
              @operand_a = operand_a
              @operand_b = operand_b
              freeze
            end
          end

          class IntegerDivision < IntegerBinary
            def initialize(operand_a:, operand_b:, result: nil)
              super(operand_a: operand_a.to_i, operand_b: operand_b.to_i,
                    result: result)
            end
          end

          class Idiv < IntegerDivision
            register_as "idiv", **BINARY_DEFAULT

            def self.calculate(left, right)
              return if right.zero?

              # PostScript truncates toward zero, including negative quotients.
              (left - left.remainder(right)) / right
            end
          end

          class Mod < IntegerDivision
            register_as "mod", **BINARY_DEFAULT

            def self.calculate(left, right)
              left.remainder(right) unless right.zero?
            end
          end

          class Neg < Operator
            register_as "neg", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Abs < Operator
            register_as "abs", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Ceiling < Operator
            register_as "ceiling", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Floor < Operator
            register_as "floor", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Round < Operator
            register_as "round", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Truncate < Operator
            register_as "truncate", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Sqrt < Operator
            register_as "sqrt", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Atan < Operator
            register_as "atan", **BINARY_DEFAULT
            def self.from_operands(stack)
              b = stack.pop_number
              a = stack.pop_number
              new(operand_a: a, operand_b: b)
            end
            attr_reader :operand_a, :operand_b

            def initialize(operand_a:, operand_b:)
              @operand_a = operand_a
              @operand_b = operand_b
              freeze
            end
          end

          class Cos < Operator
            register_as "cos", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Sin < Operator
            register_as "sin", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Ln < Operator
            register_as "ln", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Log < Operator
            register_as "log", **UNARY_DEFAULT
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop_number)
            end
          end

          class Exp < Operator
            register_as "exp", **BINARY_DEFAULT
            def self.from_operands(stack)
              b = stack.pop_number
              a = stack.pop_number
              new(operand_a: a, operand_b: b)
            end
            attr_reader :operand_a, :operand_b

            def initialize(operand_a:, operand_b:)
              @operand_a = operand_a
              @operand_b = operand_b
              freeze
            end
          end

          class Rand < Operator
            register_as "rand", produces: 1
          end

          class Rrand < Operator
            register_as "rrand", produces: 1
          end

          class Srand < Operator
            register_as "srand", consumes: 1
            attr_reader :seed

            def initialize(seed:)
              @seed = seed
              freeze
            end

            def self.from_operands(stack)
              new(seed: stack.pop_number.to_i)
            end
          end
        end
      end
    end
  end
end
