# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Operators
        module Resource
          class KeyedResource < Operator
            attr_reader :key, :category

            def initialize(key:, category:)
              super()
              @key = key
              @category = category
              freeze
            end

            def self.from_operands(stack)
              category = stack.pop
              new(key: stack.pop, category: category)
            end
          end

          class Findresource < KeyedResource
            register_as "findresource", consumes: 2, produces: 1
            alias name key

            def operand_values = [key, category]
          end

          class Undefineresource < KeyedResource
            register_as "undefineresource", consumes: 2
          end

          class Resourcestatus < KeyedResource
            # Model the success case (status, size, true). A miss pushes false.
            register_as "resourcestatus", consumes: 2, produces: 3
          end

          class Defineresource < Operator
            register_as "defineresource", consumes: 3, produces: 1
            attr_reader :key, :instance, :category

            def initialize(key:, instance:, category:)
              super()
              @key = key
              @instance = instance
              @category = category
              freeze
            end

            alias name key

            def operand_values = [key, instance, category]

            def self.from_operands(stack)
              category = stack.pop
              instance = stack.pop
              new(key: stack.pop, instance: instance, category: category)
            end
          end

          class Resourceforall < Operator
            register_as "resourceforall", consumes: 4
            attr_reader :template, :procedure, :scratch, :category

            def initialize(template:, procedure:, scratch:, category:)
              super()
              @template = template
              @procedure = procedure
              @scratch = scratch
              @category = category
              freeze
            end

            def self.from_operands(stack)
              category = stack.pop
              scratch = stack.pop
              procedure = stack.pop
              new(template: stack.pop, procedure: procedure, scratch: scratch,
                  category: category)
            end
          end
        end
      end
    end
  end
end
