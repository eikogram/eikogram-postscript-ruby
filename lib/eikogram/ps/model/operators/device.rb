# frozen_string_literal: true

module Eikogram
  module Ps
    module Model
      module Operators
        module Device
          class Showpage < Operator
            register_as "showpage"
          end

          class Copypage < Operator
            register_as "copypage"
          end

          class Nulldevice < Operator
            register_as "nulldevice"
          end

          class Currentpagedevice < Operator
            register_as "currentpagedevice", produces: 1
          end

          class Setpagedevice < Operator
            register_as "setpagedevice", consumes: 1
            attr_reader :dictionary

            def initialize(dictionary:)
              super()
              @dictionary = dictionary
              freeze
            end

            def operand_values = [dictionary]

            def self.from_operands(stack)
              new(dictionary: stack.pop)
            end
          end
        end
      end
    end
  end
end
