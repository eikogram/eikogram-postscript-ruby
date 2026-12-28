# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Operators
        module Painting
          class Stroke < Operator
            register_as "stroke", consumes: 0, produces: 0
          end

          class Fill < Operator
            register_as "fill", consumes: 0, produces: 0
          end

          class Eofill < Operator
            register_as "eofill", consumes: 0, produces: 0
          end

          class Clip < Operator
            register_as "clip", consumes: 0, produces: 0
          end

          class Eoclip < Operator
            register_as "eoclip", consumes: 0, produces: 0
          end

          # Operand forms are documented on Path::RectOperands.
          class Rectfill < Operator
            include Path::RectOperands

            register_as "rectfill", consumes: nil
          end

          class Rectstroke < Operator
            include Path::RectOperands

            register_as "rectstroke", consumes: nil

            class << self
              private

              def matrix_allowed? = true
            end
          end

          # Shared operand handling for the Level 2 user-path operators.
          # A user path is an array, procedure or encoded string; an
          # optional trailing matrix is a six-number array that sits on top
          # of a user path.
          module UserPathOperands
            ARITHMETIC = [
              Arithmetic::Add, Arithmetic::Sub, Arithmetic::Mul, Arithmetic::Div,
              Arithmetic::Idiv, Arithmetic::Mod, Arithmetic::Neg, Arithmetic::Abs,
              Arithmetic::Ceiling, Arithmetic::Floor, Arithmetic::Round,
              Arithmetic::Truncate, Arithmetic::Sqrt, Arithmetic::Atan,
              Arithmetic::Cos, Arithmetic::Sin, Arithmetic::Ln, Arithmetic::Log,
              Arithmetic::Exp
            ].freeze
            SEQUENCE = [Literals::ArrayLiteral, Literals::StringLiteral,
                        Literals::HexLiteral, Literals::Procedure].freeze

            def self.sequence?(value)
              return value.operator_keyword == "upath" if value.is_a?(Computed)

              SEQUENCE.any? { |k| value.is_a?(k) }
            end

            def self.matrix?(value)
              return value.operator_keyword == "matrix" if value.is_a?(Computed)

              value.is_a?(Literals::ArrayLiteral) && numeric_count(value) == 6
            end

            # Arrays retain the expression tokens. Count numeric results
            # without evaluating the arithmetic or changing the source array.
            def self.numeric_count(array)
              depth = 0
              array.each do |entry|
                case entry
                when Numeric, Literals::Number
                  depth += 1
                when *ARITHMETIC
                  return if depth < entry.class.consumes

                  depth += entry.class.produces - entry.class.consumes
                else
                  return
                end
              end
              depth
            end
            private_class_method :numeric_count

            # Pops "x y" and returns [x, y].
            def self.pop_point(stack)
              y_value = stack.pop_number
              [stack.pop_number, y_value]
            end

            # A matrix is on top only when a user path sits right below it.
            def self.matrix_on_top?(stack)
              matrix?(stack.peek) && sequence?(stack.peek(1))
            end

            # +ustroke+ and +ustrokepath+ shape: +userpath [matrix] op+.
            module Single
              def self.included(base)
                base.extend(ClassMethods)
              end

              attr_reader :userpath, :matrix

              def initialize(userpath:, matrix: nil)
                @userpath = userpath
                @matrix = matrix
                freeze
              end

              def operand_values
                matrix ? [userpath, matrix] : [userpath]
              end

              module ClassMethods
                def from_operands(stack)
                  matrix = stack.pop if matrix_allowed? &&
                    UserPathOperands.matrix_on_top?(stack)
                  new(userpath: stack.pop, matrix: matrix)
                end

                private

                def matrix_allowed? = false
              end
            end

            # +infill+, +ineofill+ and +instroke+ shape: +x y op+ or
            # +userpath op+ (the point test uses a user path).
            module Probe
              def self.included(base)
                base.extend(ClassMethods)
              end

              # +point+ is [x, y] in the point form, else nil.
              attr_reader :point, :userpath

              def initialize(point: nil, userpath: nil)
                @point = point&.freeze
                @userpath = userpath
                freeze
              end

              def x = point&.first
              def y = point&.last

              # True when written as +x y+ rather than a user path.
              def point_form? = userpath.nil?

              def operand_values
                point_form? ? point : [userpath]
              end

              module ClassMethods
                def from_operands(stack)
                  if UserPathOperands.sequence?(stack.peek)
                    return new(userpath: stack.pop)
                  end

                  new(point: UserPathOperands.pop_point(stack))
                end
              end
            end

            # +inufill+, +inueofill+ and +inustroke+ shape:
            # +x y userpath [matrix] op+ or +probe userpath [matrix] op+,
            # where +probe+ is a second user path.
            module UserPathProbe
              def self.included(base)
                base.extend(ClassMethods)
              end

              # +point+ is [x, y] in the point form; +probe+ is the second
              # user path otherwise.
              attr_reader :point, :probe, :userpath, :matrix

              def initialize(userpath:, point: nil, probe: nil, matrix: nil)
                @point = point&.freeze
                @probe = probe
                @userpath = userpath
                @matrix = matrix
                freeze
              end

              def x = point&.first
              def y = point&.last

              # True when written as +x y userpath+.
              def point_form? = probe.nil?

              def operand_values
                head = point_form? ? point : [probe]
                head + [userpath] + (matrix ? [matrix] : [])
              end

              module ClassMethods
                def from_operands(stack)
                  matrix = stack.pop if matrix_allowed? &&
                    UserPathOperands.matrix_on_top?(stack) &&
                    probe_below_path?(stack)
                  userpath = stack.pop
                  if UserPathOperands.sequence?(stack.peek)
                    return new(userpath: userpath, probe: stack.pop,
                               matrix: matrix)
                  end

                  new(userpath: userpath,
                      point: UserPathOperands.pop_point(stack),
                      matrix: matrix)
                end

                private

                # A six-number array can itself be the second path. Taking
                # it as a matrix must leave a probe path or both coordinates.
                def probe_below_path?(stack)
                  UserPathOperands.sequence?(stack.peek(2)) || stack.length >= 4
                end

                def matrix_allowed? = false
              end
            end
          end

          # userpath ufill -
          class Ufill < Operator
            include UserPathOperands::Single

            register_as "ufill", consumes: 1
          end

          # userpath ueofill -
          class Ueofill < Operator
            include UserPathOperands::Single

            register_as "ueofill", consumes: 1
          end

          # userpath [matrix] ustroke -
          class Ustroke < Operator
            include UserPathOperands::Single

            register_as "ustroke", consumes: nil

            class << self
              private

              def matrix_allowed? = true
            end
          end

          # userpath [matrix] ustrokepath -
          class Ustrokepath < Operator
            include UserPathOperands::Single

            register_as "ustrokepath", consumes: nil

            class << self
              private

              def matrix_allowed? = true
            end
          end

          # x y infill bool, or userpath infill bool
          class Infill < Operator
            include UserPathOperands::Probe

            register_as "infill", consumes: nil, produces: 1
          end

          # x y ineofill bool, or userpath ineofill bool
          class Ineofill < Operator
            include UserPathOperands::Probe

            register_as "ineofill", consumes: nil, produces: 1
          end

          # x y instroke bool, or userpath instroke bool
          class Instroke < Operator
            include UserPathOperands::Probe

            register_as "instroke", consumes: nil, produces: 1
          end

          # x y userpath inufill bool, or userpath1 userpath2 inufill bool
          class Inufill < Operator
            include UserPathOperands::UserPathProbe

            register_as "inufill", consumes: nil, produces: 1
          end

          # x y userpath inueofill bool, or userpath1 userpath2 inueofill bool
          class Inueofill < Operator
            include UserPathOperands::UserPathProbe

            register_as "inueofill", consumes: nil, produces: 1
          end

          # x y userpath [matrix] inustroke bool, or
          # userpath1 userpath2 [matrix] inustroke bool
          class Inustroke < Operator
            include UserPathOperands::UserPathProbe

            register_as "inustroke", consumes: nil, produces: 1

            class << self
              private

              def matrix_allowed? = true
            end
          end

          # form execform -
          class Execform < Operator
            register_as "execform", consumes: 1
            attr_reader :form

            def initialize(form:)
              super()
              @form = form
              freeze
            end

            def operand_values = [form]

            def self.from_operands(stack)
              new(form: stack.pop)
            end
          end
        end
      end
    end
  end
end
