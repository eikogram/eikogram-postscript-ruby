# frozen_string_literal: true

module Eikogram
  module Ps
    module Model
      module Operators
        module Container
          class Length < Operator
            register_as "length", consumes: 1, produces: 1
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop)
            end

            def push_results(stack)
              size = case operand
                     when Literals::StringBytes
                       operand.bytes.bytesize
                     when Literals::Dictionary
                       operand.entries.length
                     when Literals::Name
                       operand.value.bytesize
                     else
                       stack.array_values(operand)&.length
                     end
              push_integer_result(stack, size)
            end
          end

          class Get < Operator
            register_as "get", consumes: 2, produces: 1
            attr_reader :operand, :key

            def initialize(operand:, key:)
              @operand = operand
              @key = key
              freeze
            end

            def self.from_operands(stack)
              key = stack.pop
              coll = stack.pop
              new(operand: coll, key: key)
            end
          end

          class Put < Operator
            register_as "put", consumes: 3, produces: 0
            attr_reader :operand, :key, :value

            def initialize(operand:, key:, value:)
              @operand = operand
              @key = key
              @value = value
              freeze
            end

            def self.from_operands(stack)
              value = stack.pop
              key = stack.pop
              coll = stack.pop
              new(operand: coll, key: key, value: value)
            end
          end

          class Getinterval < Operator
            register_as "getinterval", consumes: 3, produces: 1
            attr_reader :operand, :start, :count

            def initialize(operand:, start:, count:)
              @operand = operand
              @start = start
              @count = count
              freeze
            end

            def self.from_operands(stack)
              count = stack.pop_number.to_i
              start = stack.pop_number.to_i
              coll = stack.pop
              new(operand: coll, start: start, count: count)
            end
          end

          class Putinterval < Operator
            register_as "putinterval", consumes: 3, produces: 0
            attr_reader :operand, :start, :source

            def initialize(operand:, start:, source:)
              @operand = operand
              @start = start
              @source = source
              freeze
            end

            def self.from_operands(stack)
              source = stack.pop
              start = stack.pop_number.to_i
              coll = stack.pop
              new(operand: coll, start: start, source: source)
            end
          end

          class Forall < Operator
            register_as "forall", consumes: 2, produces: 0
            attr_reader :collection, :body

            def initialize(collection:, body:)
              @collection = collection
              @body = body
              freeze
            end

            def self.from_operands(stack)
              body = stack.pop
              coll = stack.pop
              new(collection: coll, body: body)
            end
          end

          class Astore < Operator
            register_as "astore", consumes: 1, produces: 1
            attr_reader :array, :length

            def initialize(array:, length:)
              @array = array
              @length = length
              freeze
            end

            def self.from_operands(stack)
              arr = stack.pop
              length = stack.pop_number.to_i
              new(array: arr, length: length)
            end
          end

          class Search < Operator
            register_as "search", consumes: 2, produces: 1
            attr_reader :target, :pattern

            def initialize(target:, pattern:)
              @target = target
              @pattern = pattern
              freeze
            end

            def self.from_operands(stack)
              pattern = stack.pop
              target = stack.pop
              new(target: target, pattern: pattern)
            end
          end

          class Anchorsearch < Operator
            register_as "anchorsearch", consumes: 2, produces: 1
            attr_reader :target, :pattern

            def initialize(target:, pattern:)
              @target = target
              @pattern = pattern
              freeze
            end

            def self.from_operands(stack)
              pattern = stack.pop
              target = stack.pop
              new(target: target, pattern: pattern)
            end
          end

          class Token < Operator
            register_as "token", consumes: 1, produces: 1
            attr_reader :target

            def initialize(target:)
              @target = target
              freeze
            end

            def self.from_operands(stack)
              new(target: stack.pop)
            end
          end

          class String < Operator
            register_as "string", consumes: 1, produces: 1
            attr_reader :count

            def initialize(count:)
              @count = count
              freeze
            end

            def self.from_operands(stack)
              new(count: stack.pop_number.to_i)
            end
          end

          class Cvs < Operator
            register_as "cvs", consumes: 2, produces: 1
            attr_reader :value, :target

            def initialize(value:, target:)
              @value = value
              @target = target
              freeze
            end

            def self.from_operands(stack)
              target = stack.pop
              value = stack.pop
              new(value: value, target: target)
            end
          end

          class Array < Operator
            register_as "array", consumes: 1, produces: 1
            attr_reader :count

            def initialize(count:)
              @count = count
              freeze
            end

            def self.from_operands(stack)
              new(count: Computed.integer(stack.pop))
            end
          end

          class Aload < Operator
            register_as "aload", consumes: 1, produces: nil
            attr_reader :array

            def initialize(array:)
              @array = array
              freeze
            end

            def self.from_operands(stack)
              new(array: stack.pop)
            end

            def push_results(stack)
              values = stack.array_values(array)
              stack.load_elements(values) if values
              stack.push(array)
            end
          end

          class Packedarray < Operator
            register_as "packedarray", consumes: nil, produces: 1
            attr_reader :count, :elements

            def initialize(count:, elements:)
              @count = count
              @elements = elements.freeze
              freeze
            end

            def self.from_operands(stack)
              count = Computed.integer(stack.pop)
              size = count.to_i.clamp(0, stack.length)
              elements = ::Array.new(size) { stack.pop }.reverse
              new(count: count, elements: elements)
            end

            def push_results(stack)
              return super unless count == elements.length

              reference = Computed.new(operator_keyword: keyword)
              stack.push_array(reference, elements)
            end
          end

          class UnaryOperand < Operator
            attr_reader :operand

            def initialize(operand:)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop)
            end
          end

          class Cvi < UnaryOperand
            register_as "cvi", consumes: 1, produces: 1

            def push_results(stack)
              value = case operand
                      when Literals::Number then operand.to_i
                      when Literals::StringLiteral, Literals::HexLiteral
                        number = Float(operand.bytes, exception: false)
                        number.to_i if number&.finite?
                      else Computed.integer(operand)
                      end
              push_integer_result(stack, value)
            end
          end

          # Keep the source token intact. The parse stack represents
          # executable arrays as procedures and literal arrays as data.
          class ExecutionAttribute < UnaryOperand
            def push_results(stack)
              stack.push(result(stack))
            end

            private

            def result(stack)
              value = operand
              case value
              when Literals::Name
                Literals::Name.new(value.value, literal: is_a?(Cvlit))
              when Literals::Procedure
                is_a?(Cvlit) ? Literals::ArrayLiteral.new(value.body) : value
              else
                values = stack.array_values(value) if is_a?(Cvx)
                values ? Literals::Procedure.new(values) : value
              end
            end
          end

          class Cvlit < ExecutionAttribute
            register_as "cvlit", consumes: 1, produces: 1
          end

          class Cvn < UnaryOperand
            register_as "cvn", consumes: 1, produces: 1

            def push_results(stack)
              return super unless operand.is_a?(Literals::StringBytes)

              stack.push(Literals::Name.new(operand.bytes, literal: true))
            end
          end

          class Cvr < UnaryOperand
            register_as "cvr", consumes: 1, produces: 1
          end

          class Cvx < ExecutionAttribute
            register_as "cvx", consumes: 1, produces: 1
          end

          class Rcheck < UnaryOperand
            register_as "rcheck", consumes: 1, produces: 1
          end

          class Wcheck < UnaryOperand
            register_as "wcheck", consumes: 1, produces: 1
          end

          class Xcheck < UnaryOperand
            register_as "xcheck", consumes: 1, produces: 1
          end

          class Type < UnaryOperand
            register_as "type", consumes: 1, produces: 1
          end

          class Setpacking < UnaryOperand
            register_as "setpacking", consumes: 1
          end

          class Setglobal < UnaryOperand
            register_as "setglobal", consumes: 1
          end

          class Currentglobal < Operator
            register_as "currentglobal", produces: 1
          end
        end
      end
    end
  end
end
