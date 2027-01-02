# frozen_string_literal: true

module Eikogram
  module Ps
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

          class Initmatrix < Operator
            register_as "initmatrix"
          end

          class MatrixDestination < Operator
            attr_reader :matrix

            def initialize(matrix:)
              @matrix = matrix
              freeze
            end

            def operand_values = [matrix]

            def self.from_operands(stack)
              new(matrix: stack.pop)
            end
          end

          class Defaultmatrix < MatrixDestination
            register_as "defaultmatrix", consumes: 1, produces: 1
          end

          class Identmatrix < MatrixDestination
            register_as "identmatrix", consumes: 1, produces: 1
          end

          class Invertmatrix < Operator
            register_as "invertmatrix", consumes: 2, produces: 1
            attr_reader :matrix, :destination

            def initialize(matrix:, destination:)
              @matrix = matrix
              @destination = destination
              freeze
            end

            def operand_values = [matrix, destination]

            def self.from_operands(stack)
              destination = stack.pop
              new(matrix: stack.pop, destination: destination)
            end
          end

          class Concatmatrix < Operator
            register_as "concatmatrix", consumes: 3, produces: 1
            attr_reader :matrix1, :matrix2, :destination

            def initialize(matrix1:, matrix2:, destination:)
              @matrix1 = matrix1
              @matrix2 = matrix2
              @destination = destination
              freeze
            end

            def operand_values = [matrix1, matrix2, destination]

            def self.from_operands(stack)
              destination = stack.pop
              matrix2 = stack.pop
              new(matrix1: stack.pop, matrix2: matrix2,
                  destination: destination)
            end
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
            MATRIX_RESULTS = %w[
              matrix defaultmatrix identmatrix invertmatrix concatmatrix
            ].freeze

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
              if value.is_a?(Computed)
                return MATRIX_RESULTS.include?(value.operator_keyword)
              end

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
