# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Operators
        module Transformations
          class Translate < Operator
            register_as "translate"
            attr_reader :tx, :ty

            def initialize(tx:, ty:)
              @tx = tx
              @ty = ty
              freeze
            end

            def operand_values
              [tx, ty]
            end

            def self.from_operands(stack)
              ty = stack.pop_number
              tx = stack.pop_number
              new(tx: tx, ty: ty)
            end
          end

          class Scale < Operator
            register_as "scale"
            attr_reader :sx, :sy

            def initialize(sx:, sy:)
              @sx = sx
              @sy = sy
              freeze
            end

            def operand_values
              [sx, sy]
            end

            def self.from_operands(stack)
              sy = stack.pop_number
              sx = stack.pop_number
              new(sx: sx, sy: sy)
            end
          end

          class Rotate < Operator
            register_as "rotate"
            attr_reader :angle

            def initialize(angle:)
              @angle = angle
              freeze
            end

            def self.from_operands(stack)
              new(angle: stack.pop_number)
            end
          end

          class Concat < Operator
            register_as "concat"
            attr_reader :matrix

            def initialize(matrix:)
              @matrix = matrix
              freeze
            end

            def operand_values
              @matrix.dup
            end

            def self.from_operands(stack)
              new(matrix: stack.pop)
            end
          end

          class Matrix < Operator
            register_as "matrix", consumes: 0, produces: 1
          end

          class Currentmatrix < Operator
            register_as "currentmatrix"
          end

          class Setmatrix < Operator
            register_as "setmatrix"
            attr_reader :matrix

            def initialize(matrix:)
              @matrix = matrix
              freeze
            end

            def self.from_operands(stack)
              new(matrix: stack.pop)
            end
          end

          class CoordinateTransform < Operator
            attr_reader :x, :y, :matrix

            def initialize(x:, y:, matrix: nil)
              @x = x
              @y = y
              @matrix = matrix
              freeze
            end

            def operand_values
              [x, y, matrix].compact
            end

            def self.from_operands(stack)
              matrix = stack.pop if matrix?(stack.peek)
              y = stack.pop_number
              new(x: stack.pop_number, y: y, matrix: matrix)
            end

            def self.matrix?(value)
              return value.operator_keyword == "matrix" if value.is_a?(Computed)

              value.is_a?(Literals::ArrayLiteral) || value.is_a?(Array)
            end
            private_class_method :matrix?
          end

          class Transform < CoordinateTransform
            register_as "transform", consumes: nil, produces: 2
          end

          class Dtransform < CoordinateTransform
            register_as "dtransform", consumes: nil, produces: 2
          end

          class Itransform < CoordinateTransform
            register_as "itransform", consumes: nil, produces: 2
          end

          class Idtransform < CoordinateTransform
            register_as "idtransform", consumes: nil, produces: 2
          end
        end
      end
    end
  end
end
