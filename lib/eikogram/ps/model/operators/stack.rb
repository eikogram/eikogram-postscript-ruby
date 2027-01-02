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

            def self.from_operands(stack)
              stack.pop
              stack.pop
              new
            end
          end

          class Dup < Operator
            register_as "dup", consumes: 1, produces: 2

            def self.from_operands(stack)
              stack.pop
              new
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

            COMPOSITE_RESULTS = %w[array string dict matrix currentdict].freeze

            def self.from_operands(stack)
              top = stack.pop
              if top.is_a?(Literals::Number) || top.is_a?(Numeric)
                return copy_items(stack, top.to_i)
              end

              operator = from_destination(stack, top)
              stack.push(Computed.new(operator_keyword: registered_keyword))
              operator
            end

            def self.copy_items(stack, count)
              # Each push moves the next original into the same offset.
              if count.between?(1, stack.length)
                count.times { stack.push(stack.peek(count - 1)) }
              end
              new(count: count)
            end

            def self.from_destination(stack, top)
              # An unresolved count must not consume an unrelated source.
              if top.is_a?(Computed) &&
                  !COMPOSITE_RESULTS.include?(top.operator_keyword)
                return new(count: top)
              end

              new(source: stack.pop, destination: top)
            end
            private_class_method :copy_items, :from_destination
          end
        end
      end
    end
  end
end
