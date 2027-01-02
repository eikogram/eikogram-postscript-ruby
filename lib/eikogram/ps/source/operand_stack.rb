# frozen_string_literal: true

module Eikogram
  module Ps
    module Source
      # Parse-time operand stack. Wraps an Array with type-aware pops.
      class OperandStack
        # Count all variable-size expansions, including values subsequently
        # consumed by packedarray. Nested builders share one document budget.
        class ExpansionBudget
          # Allow a full 64K stack expansion even in a small document,
          # then keep additional allocation linear in the input size.
          BASE_ALLOWANCE = 65_536

          def initialize(token_count)
            @limit = BASE_ALLOWANCE + token_count
            @remaining = @limit
          end

          # Reusing a procedure's literals costs space only while they are
          # on the stack. Count bulk copies separately as they can be retained
          # by a packed array or dictionary after being popped.
          def check_depth(depth)
            if depth > @limit
              raise SizeLimitError, "parse-time operand expansion limit exceeded"
            end
          end

          def consume(count)
            if count > @remaining
              raise SizeLimitError, "parse-time operand expansion limit exceeded"
            end

            @remaining -= count
          end
        end

        def initialize(token_count: 0, budget: ExpansionBudget.new(token_count),
                       arrays: {}.compare_by_identity)
          @budget = budget
          @arrays = arrays
          @items = []
        end

        def nested
          self.class.new(budget: @budget, arrays: @arrays)
        end

        # The AST retains the source expressions. Track their results by
        # identity so even arrays loaded from another array keep their values.
        def push_array(reference, values)
          @arrays[reference] = values.freeze
          push(reference)
        end

        def array_values(reference)
          @arrays.fetch(reference) do
            case reference
            when Model::Literals::ArrayLiteral then reference.elements
            when Model::Literals::Procedure then reference.body
            end
          end
        end

        def copy(count)
          return unless count&.between?(1, length)

          reserve_expansion(count)
          @items.concat(@items.last(count))
        end

        def load_elements(array)
          reserve_expansion(array.length)
          array.each { |element| push(element) }
        end

        def reserve_expansion(count)
          @budget.consume(count)
        end

        def push(value)
          @budget.check_depth(@items.length + 1)
          @items.push(value)
          self
        end
        alias << push

        def pop
          return Model::Computed.new(operator_keyword: "(missing)") if @items.empty?

          @items.pop
        end

        def pop_number(default_on_empty: nil)
          return default_on_empty if @items.empty? && !default_on_empty.nil?

          value = pop
          if value.is_a?(Model::Literals::Number) || value.is_a?(Numeric)
            # Even a finite integer can overflow when converted to a float.
            return Source.finite_float(value)
          end

          # Parse-time fallback: a Name (e.g. /x defined via def) or a
          # Computed sentinel (e.g. result of an arithmetic op) cannot
          # be evaluated to a number yet. Return 0 so the operator
          # instance can be built; the visitor will re-resolve at
          # runtime if the program is executed.
          0.0
        end

        def peek(offset = 0)
          @items[-1 - offset]
        end

        def length
          @items.length
        end

        def empty?
          @items.empty?
        end

        def to_a
          @items.dup
        end
      end
    end
  end
end
