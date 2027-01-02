# frozen_string_literal: true

module Eikogram
  module Ps
    module Model
      # Common base for every PS operator. Subclasses live under
      # Model::Operators::* grouped by PLRM chapter.
      #
      # Each operator declares:
      # - +keyword+ (the PS source token, e.g. "moveto")
      # - typed operand fields via +attr_reader+
      # - +self.from_operands(stack)+ that pops operands and returns a new
      #   frozen instance
      # - +self.visit_name+ (defaults to the keyword)
      # - +self.consumes+ / +self.produces+ (stack arity). +consumes+ is nil
      #   when the count is variable and only known at run time
      #   (+setcolor+, +setpattern+).
      # - +result_type+ when a result has a known type but no parse-time value
      #
      # The visitor calls +operator.accept(visitor, ctx)+ which routes to
      # +visitor.visit_<visit_name>(operator, ctx)+ via +public_send+.
      class Operator
        class << self
          # Register this class under +keyword+ in the global Registry.
          # Called at the bottom of each subclass definition.
          #
          # The keyword, +consumes+ and +produces+ are GLOBAL READ-ONLY: set
          # once when the category loads (which happens in the main Ractor)
          # and never mutated again. The frozen keyword is what keeps these
          # class ivars shareable, so worker Ractors can read them.
          def register_as(keyword, consumes: 0, produces: 0, result_type: nil)
            keyword = keyword.dup.freeze
            Operators.register(keyword, self)
            @registered_keyword = keyword
            @consumes = consumes
            @produces = produces
            @result_type = result_type
          end

          attr_reader :consumes, :produces, :registered_keyword, :result_type

          # Language level from the vocabulary, or nil if unregistered.
          def language_level
            registered_keyword && Vocabulary.level(registered_keyword)
          end

          # Default: a no-op factory that pops nothing. Subclasses
          # override to consume operands off the parse stack.
          def from_operands(_stack)
            new
          end
        end

        # The PS source token this operator is registered under, e.g.
        # "moveto". Read from the class rather than defined per subclass with
        # define_method: a method defined with a Proc from another Ractor
        # cannot be called there, and categories load in the main Ractor.
        def keyword
          self.class.registered_keyword
        end

        # The visitor method this operator dispatches to. Defaults to the
        # keyword; +UnknownOperator+ and +InvokeProcedure+ override it.
        def visit_name
          self.class.registered_keyword
        end

        def accept(visitor, ctx)
          visitor.dispatch(:"visit_#{visit_name}", self, ctx)
        end

        def operator? = true

        # Most results are unknown until execution. Operators that rearrange
        # known values can put those values back on the parse stack directly.
        def push_results(stack)
          self.class.produces.to_i.times do
            stack.push(Computed.new(operator_keyword: keyword,
                                    result_type: self.class.result_type))
          end
        end

        def push_integer_result(stack, value)
          # Out-of-range arithmetic results cannot supply an integer count.
          value = nil unless value&.between?(-2**31, (2**31) - 1)
          stack.push(Computed.new(operator_keyword: keyword,
                                  result_type: :integer,
                                  integer_value: value))
        end
        private :push_integer_result

        # Language level from the vocabulary for this operator's keyword.
        def language_level
          Vocabulary.level(keyword)
        end
      end

      # A result can be known to be an integer even when its value is
      # unavailable (e.g. rand). This distinguishes counts from composites.
      Computed = ::Struct.new(:operator_keyword, :integer_value, :result_type,
                              keyword_init: true) do
        def self.integer_operand?(item)
          return true if item.is_a?(Computed) && item.result_type == :integer

          !integer(item).nil?
        end

        def self.integer(item)
          case item
          when Integer then item
          when Literals::Number then item.value if item.integer?
          when Computed then item.integer_value
          end
        end

        def to_s
          "<computed:#{operator_keyword}>"
        end
      end
    end
  end
end
