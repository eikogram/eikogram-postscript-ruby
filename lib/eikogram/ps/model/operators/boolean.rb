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

          class And < Operator
            register_as "and", consumes: 2, produces: 1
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

          class Or < Operator
            register_as "or", consumes: 2, produces: 1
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

          class Xor < Operator
            register_as "xor", consumes: 2, produces: 1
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
