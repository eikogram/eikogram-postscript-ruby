# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Operators
        module Color
          class Setcolorspace < Operator
            register_as "setcolorspace", consumes: 1
            attr_reader :operand

            def initialize(space:)
              @operand = if space.is_a?(Eikogram::Postscript::ColorSpace)
                           space.literal
                         else
                           space
                         end
              freeze
            end

            # Decode on demand: parsing cannot resolve executable names or
            # computed spaces. Their operands must still survive serialization.
            # ColorSpace raises ArgumentError for such unresolved values.
            def space
              Eikogram::Postscript::ColorSpace.from_literal(operand)
            end

            alias colorspace space

            def operand_values
              [operand]
            end

            def self.from_operands(stack)
              new(space: stack.pop)
            end
          end

          class Setcolor < Operator
            register_as "setcolor", consumes: nil

            def initialize
              freeze
            end

            def operand_values = []
          end

          class Setpattern < Operator
            register_as "setpattern", consumes: nil
            attr_reader :pattern

            def initialize(pattern:)
              @pattern = pattern
              freeze
            end

            def operand_values = [pattern]

            def self.from_operands(stack)
              new(pattern: stack.pop)
            end
          end

          class Shfill < Operator
            register_as "shfill", consumes: 1
            attr_reader :shading

            def initialize(shading:)
              @shading = shading
              freeze
            end

            def operand_values = [shading]

            def self.from_operands(stack)
              new(shading: stack.pop)
            end
          end

          # pattern matrix makepattern pattern'
          class Makepattern < Operator
            register_as "makepattern", consumes: 2, produces: 1
            attr_reader :pattern, :matrix

            def initialize(pattern:, matrix:)
              @pattern = pattern
              @matrix = matrix
              freeze
            end

            def operand_values = [pattern, matrix]

            def self.from_operands(stack)
              matrix = stack.pop
              new(pattern: stack.pop, matrix: matrix)
            end
          end

          # width height bits matrix datasrc0 ... datasrcN-1 multi ncomp
          # colorimage -
          #
          # +sources+ holds one data source, or +ncomp+ of them when +multi+
          # is true. +multi+ is true or false when the source wrote a boolean,
          # otherwise the unresolved operand itself.
          class Colorimage < Operator
            register_as "colorimage", consumes: nil
            attr_reader :width, :height, :bits, :matrix, :sources, :multi,
                        :ncomp

            def initialize(width:, height:, bits:, matrix:, sources:,
                           multi:, ncomp:)
              @width = width
              @height = height
              @bits = bits
              @matrix = matrix
              @sources = sources.dup.freeze
              @multi = multi
              @ncomp = ncomp
              freeze
            end

            def multi? = multi == true

            # The single data source (the first one for the multi form).
            def source = sources.first

            def operand_values
              [width, height, bits, matrix, *sources, multi, ncomp]
            end

            def self.from_operands(stack)
              ncomp = stack.pop_number.to_i
              multi = boolean(stack.pop)
              sources = pop_sources(stack, multi, ncomp)
              matrix = stack.pop
              bits = stack.pop_number.to_i
              height = stack.pop_number.to_i
              width = stack.pop_number.to_i
              new(width: width, height: height, bits: bits, matrix: matrix,
                  sources: sources, multi: multi, ncomp: ncomp)
            end

            # +true+ and +false+ parse as operators that leave a Computed
            # sentinel on the operand stack.
            def self.boolean(value)
              return value if [true, false].include?(value)

              case value
              in Computed[operator_keyword: "true"] then true
              in Computed[operator_keyword: "false"] then false
              else value
              end
            end
            private_class_method :boolean

            # Only RGB and CMYK need extra sources. For unsupported counts,
            # keep the single-source shape and leave earlier operands alone.
            def self.pop_sources(stack, multi, ncomp)
              return [stack.pop] unless multi == true && [3, 4].include?(ncomp)

              Array.new(ncomp) { stack.pop }.reverse
            end
            private_class_method :pop_sources
          end

          class Setgray < Operator
            register_as "setgray"
            attr_reader :gray

            def initialize(gray:)
              @gray = gray
              freeze
            end

            def operand_values
              [gray]
            end

            def self.from_operands(stack)
              new(gray: stack.pop_number)
            end
          end

          class Setrgbcolor < Operator
            register_as "setrgbcolor"
            attr_reader :red, :green, :blue

            def initialize(red:, green:, blue:)
              @red = red
              @green = green
              @blue = blue
              freeze
            end

            def operand_values
              [red, green, blue]
            end

            def self.from_operands(stack)
              blue = stack.pop_number
              green = stack.pop_number
              red = stack.pop_number
              new(red: red, green: green, blue: blue)
            end
          end

          class Setcmykcolor < Operator
            register_as "setcmykcolor"
            attr_reader :cyan, :magenta, :yellow, :key

            def initialize(cyan:, magenta:, yellow:, key:)
              @cyan = cyan
              @magenta = magenta
              @yellow = yellow
              @key = key
              freeze
            end

            def self.from_operands(stack)
              key = stack.pop_number
              yellow = stack.pop_number
              magenta = stack.pop_number
              cyan = stack.pop_number
              new(cyan: cyan, magenta: magenta, yellow: yellow, key: key)
            end

            def operand_values
              [cyan, magenta, yellow, key]
            end
          end

          class Sethsbcolor < Operator
            register_as "sethsbcolor"
            attr_reader :hue, :saturation, :brightness

            def initialize(hue:, saturation:, brightness:)
              @hue = hue
              @saturation = saturation
              @brightness = brightness
              freeze
            end

            def self.from_operands(stack)
              brightness = stack.pop_number
              saturation = stack.pop_number
              hue = stack.pop_number
              new(hue: hue, saturation: saturation, brightness: brightness)
            end

            def operand_values
              [hue, saturation, brightness]
            end
          end
        end
      end
    end
  end
end
