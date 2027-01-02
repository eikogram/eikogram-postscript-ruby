# frozen_string_literal: true

module Eikogram
  module Ps
    module Model
      module Operators
        module Stack
          class Pop < Operator
            register_as "pop", consumes: 1, produces: 0

            def self.from_operands(stack)
              stack.pop
              new
            end
          end

          class Exch < Operator
            register_as "exch", consumes: 2, produces: 2

            def initialize(lower: nil, upper: nil)
              @lower = lower
              @upper = upper
              freeze
            end

            def self.from_operands(stack)
              upper = stack.pop
              new(lower: stack.pop, upper: upper)
            end

            def push_results(stack)
              stack.push(@upper).push(@lower)
            end
          end

          class Dup < Operator
            register_as "dup", consumes: 1, produces: 2

            def initialize(operand: nil)
              @operand = operand
              freeze
            end

            def self.from_operands(stack)
              new(operand: stack.pop)
            end

            def push_results(stack)
              stack.push(@operand).push(@operand)
            end
          end

          class Index < Operator
            register_as "index", consumes: 1, produces: 1
            attr_reader :index

            def initialize(index:)
              @index = index
              freeze
            end

            def self.from_operands(stack)
              new(index: stack.pop_number.to_i)
            end
          end

          class Roll < Operator
            register_as "roll", consumes: 2, produces: 0
            attr_reader :count, :positions

            def initialize(count:, positions:)
              @count = count
              @positions = positions
              freeze
            end

            def self.from_operands(stack)
              positions = stack.pop_number.to_i
              count = stack.pop_number.to_i
              new(count: count, positions: positions)
            end
          end

          class Clear < Operator
            register_as "clear", consumes: 0, produces: 0
          end

          class Count < Operator
            register_as "count", consumes: 0, produces: 1
          end

          class Mark < Operator
            register_as "mark", produces: 1
          end

          class Cleartomark < Operator
            register_as "cleartomark", consumes: nil

            def self.from_operands(stack)
              depth = (0...stack.length).find do |offset|
                item = stack.peek(offset)
                item.is_a?(Computed) && item.operator_keyword == "mark"
              end
              (depth + 1).times { stack.pop } if depth
              new
            end
          end

          class Counttomark < Operator
            register_as "counttomark", produces: 1
          end

          class Copy < Operator
            # The count form copies a variable number of objects. The
            # composite form returns the destination after copying into it.
            register_as "copy", consumes: nil, produces: nil
            attr_reader :count, :source, :destination

            def initialize(count: nil, source: nil, destination: nil)
              @count = count
              @source = source
              @destination = destination
              freeze
            end

            # A computed destination can come from a lookup or any number
            # of composite operations. Only assume a count for numeric results.
            COUNT_RESULTS = %w[
              abs add bitshift ceiling count countdictstack counttomark cvi
              floor idiv length maxlength mod mul neg rand round rrand sub
              truncate
            ].freeze

            def self.from_operands(stack)
              top = stack.pop
              if top.is_a?(Literals::Number) || top.is_a?(Numeric)
                return copy_items(stack, top.to_i)
              end

              operator = if computed_count?(top)
                           new(count: top)
                         else
                           new(source: stack.pop, destination: top)
                         end
              stack.push(Computed.new(operator_keyword: registered_keyword))
              operator
            end

            def self.computed_count?(item)
              item.is_a?(Computed) &&
                COUNT_RESULTS.include?(item.operator_keyword)
            end

            def self.copy_items(stack, count)
              # Each push moves the next original into the same offset.
              if count.between?(1, stack.length)
                count.times { stack.push(stack.peek(count - 1)) }
              end
              new(count: count)
            end

            private_class_method :copy_items, :computed_count?
          end
        end
      end
    end
  end
end
