# frozen_string_literal: true

module Eikogram
  module Ps
    module Model
      module Operators
        module Boolean
          # PS boolean literals. They look like operator tokens but
          # push constant Boolean values. Modeled as zero-arity
          # operators so the parser/registry handle them naturally.
          class True < Operator
            register_as "true", consumes: 0, produces: 1
          end

          class False < Operator
            register_as "false", consumes: 0, produces: 1
          end

          class Eq < Operator
            register_as "eq", consumes: 2, produces: 1
            def self.from_operands(stack)
              b = stack.pop
              a = stack.pop
              new(operand_a: a, operand_b: b)
            end
            attr_reader :operand_a, :operand_b

            def initialize(operand_a:, operand_b:)
              @operand_a = operand_a
              @operand_b = operand_b
              freeze
            end
          end

          class Ne < Operator
            register_as "ne", consumes: 2, produces: 1
            def self.from_operands(stack)
              b = stack.pop
              a = stack.pop
              new(operand_a: a, operand_b: b)
            end
            attr_reader :operand_a, :operand_b

            def initialize(operand_a:, operand_b:)
              @operand_a = operand_a
              @operand_b = operand_b
              freeze
            end
          end

          class Gt < Operator
            register_as "gt", consumes: 2, produces: 1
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

          class Ge < Operator
            register_as "ge", consumes: 2, produces: 1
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

          class Lt < Operator
            register_as "lt", consumes: 2, produces: 1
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

          class Le < Operator
            register_as "le", consumes: 2, produces: 1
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

          # The same operators accept booleans or integers. Only the
          # bitwise form can supply an integer to a later stack operator.
          class LogicalBinary < Operator
            attr_reader :operand_a, :operand_b

            def self.from_operands(stack)
              b = stack.pop
              new(operand_a: stack.pop, operand_b: b)
            end

            def initialize(operand_a:, operand_b:)
              @operand_a = operand_a
              @operand_b = operand_b
              freeze
            end

            def push_results(stack)
              return super unless Computed.integer_operand?(operand_a) ||
                Computed.integer_operand?(operand_b)

              left = Computed.integer(operand_a)
              right = Computed.integer(operand_b)
              result = calculate(left, right) if left && right
              push_integer_result(stack, result)
            end
          end

          class And < LogicalBinary
            register_as "and", consumes: 2, produces: 1

            private

            def calculate(left, right) = left & right
          end

          class Or < LogicalBinary
            register_as "or", consumes: 2, produces: 1

            private

            def calculate(left, right) = left | right
          end

          class Xor < LogicalBinary
            register_as "xor", consumes: 2, produces: 1

            private

            def calculate(left, right) = left ^ right
          end

          class Not < Operator
            register_as "not", consumes: 1, produces: 1
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop)
            end

            def push_results(stack)
              return super unless Computed.integer_operand?(operand)

              value = Computed.integer(operand)
              push_integer_result(stack, value && ~value)
            end
          end

          class Bitshift < Operator
            register_as "bitshift", consumes: 2, produces: 1

            def self.from_operands(stack)
              bits = Computed.integer(stack.peek)
              input = Computed.integer(stack.peek(1))
              shift = stack.pop_number.to_i
              value = stack.pop_number.to_i
              result = evaluate(input, bits) if input && bits
              new(operand: value, shift: shift, result: result)
            end
            attr_reader :operand, :shift

            def initialize(operand:, shift:, result: nil)
              @operand = operand
              @shift = shift
              @result = result
              freeze
            end

            def push_results(stack)
              push_integer_result(stack, @result)
            end

            # PostScript shifts a 32-bit word and fills vacant bits with zero.
            def self.evaluate(input, bits)
              return 0 if bits.abs >= 32

              word = ((input & 0xffff_ffff) << bits) & 0xffff_ffff
              word >= 2**31 ? word - (2**32) : word
            end
            private_class_method :evaluate
          end
        end
      end
    end
  end
end
