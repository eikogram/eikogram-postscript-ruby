# frozen_string_literal: true

module Eikogram
  module Ps
    module Model
      module Operators
        module GraphicsState
          class Gsave < Operator
            register_as "gsave"
          end

          class Grestore < Operator
            register_as "grestore"
          end

          class Grestoreall < Operator
            register_as "grestoreall"
          end

          class Setlinewidth < Operator
            register_as "setlinewidth"
            attr_reader :width

            def initialize(width:)
              @width = width
              freeze
            end

            def operand_values
              [width]
            end

            def self.from_operands(stack)
              new(width: stack.pop_number)
            end
          end

          class Setlinecap < Operator
            register_as "setlinecap"
            attr_reader :cap_code

            def initialize(cap_code:)
              @cap_code = cap_code.to_i
              freeze
            end

            def self.from_operands(stack)
              new(cap_code: stack.pop_number.to_i)
            end
          end

          class Setlinejoin < Operator
            register_as "setlinejoin"
            attr_reader :join_code

            def initialize(join_code:)
              @join_code = join_code.to_i
              freeze
            end

            def self.from_operands(stack)
              new(join_code: stack.pop_number.to_i)
            end
          end

          class Setmiterlimit < Operator
            register_as "setmiterlimit"
            attr_reader :limit

            def initialize(limit:)
              @limit = limit
              freeze
            end

            def self.from_operands(stack)
              new(limit: stack.pop_number)
            end
          end

          class Setdash < Operator
            register_as "setdash"
            attr_reader :pattern, :offset

            def initialize(pattern:, offset:)
              @pattern = pattern
              @offset = offset
              freeze
            end

            def self.from_operands(stack)
              offset = stack.pop_number
              pattern = stack.pop
              new(pattern: pattern, offset: offset)
            end
          end

          class Currentcmykcolor < Operator
            register_as "currentcmykcolor", produces: 4
          end

          class Currentdash < Operator
            register_as "currentdash", produces: 2
          end

          class Currentgray < Operator
            register_as "currentgray", produces: 1
          end

          class Currenthsbcolor < Operator
            register_as "currenthsbcolor", produces: 3
          end

          class Currentlinecap < Operator
            register_as "currentlinecap", produces: 1
          end

          class Currentlinejoin < Operator
            register_as "currentlinejoin", produces: 1
          end

          class Currentlinewidth < Operator
            register_as "currentlinewidth", produces: 1
          end

          class Currentmiterlimit < Operator
            register_as "currentmiterlimit", produces: 1
          end

          class Currentrgbcolor < Operator
            register_as "currentrgbcolor", produces: 3
          end

          class Sethalftone < Operator
            register_as "sethalftone", consumes: 1
            attr_reader :halftone

            def initialize(halftone:)
              @halftone = halftone
              freeze
            end

            def operand_values = [halftone]

            def self.from_operands(stack)
              new(halftone: stack.pop)
            end
          end

          # Level 3: -  clipsave  -  /  -  cliprestore  -
          class Clipsave < Operator
            register_as "clipsave"
          end

          class Cliprestore < Operator
            register_as "cliprestore"
          end

          # Level 2: bool setstrokeadjust -
          class Setstrokeadjust < Operator
            register_as "setstrokeadjust", consumes: 1
            attr_reader :enabled

            def initialize(enabled:)
              @enabled = enabled
              freeze
            end

            def operand_values = [enabled]

            def self.from_operands(stack)
              new(enabled: stack.pop)
            end
          end

          # Level 2: bool setoverprint -
          class Setoverprint < Operator
            register_as "setoverprint", consumes: 1
            attr_reader :enabled

            def initialize(enabled:)
              @enabled = enabled
              freeze
            end

            def operand_values = [enabled]

            def self.from_operands(stack)
              new(enabled: stack.pop)
            end
          end

          # Level 3: number setsmoothness -
          class Setsmoothness < Operator
            register_as "setsmoothness", consumes: 1
            attr_reader :flatness

            def initialize(flatness:)
              @flatness = flatness
              freeze
            end

            def operand_values = [flatness]

            def self.from_operands(stack)
              new(flatness: stack.pop_number)
            end
          end

          # Level 2: -  gstate  gstate (a fresh graphics-state object)
          class Gstate < Operator
            register_as "gstate", produces: 1
          end

          # Level 2: gstate setgstate -
          class Setgstate < Operator
            register_as "setgstate", consumes: 1
            attr_reader :gstate

            def initialize(gstate:)
              @gstate = gstate
              freeze
            end

            def operand_values = [gstate]

            def self.from_operands(stack)
              new(gstate: stack.pop)
            end
          end

          # Level 2: gstate currentgstate gstate (fills and returns it)
          class Currentgstate < Operator
            register_as "currentgstate", consumes: 1, produces: 1
            attr_reader :gstate

            def initialize(gstate:)
              @gstate = gstate
              freeze
            end

            def operand_values = [gstate]

            def self.from_operands(stack)
              new(gstate: stack.pop)
            end
          end
        end
      end
    end
  end
end
