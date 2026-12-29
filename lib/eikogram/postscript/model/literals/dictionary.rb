# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Literals
        # Inline dictionary literal: +<< /Key (value) /Num 42 >>+.
        class Dictionary
          # The lookup table alone loses executable statements between pairs.
          attr_reader :entries, :elements

          def initialize(entries = {}, elements = nil)
            @entries = entries.dup.freeze
            @elements = (elements || entry_elements).freeze
            freeze
          end

          def [](key) = @entries[key]
          def key?(key) = @entries.key?(key)
          def each(&block) = @entries.each(&block)

          def accept(visitor, ctx)
            visitor.visit_dictionary(self, ctx)
          end

          def ==(other)
            other.is_a?(Dictionary) && other.elements == @elements
          end
          alias eql? ==

          def hash
            @elements.hash
          end

          private

          def entry_elements
            @entries.flat_map do |key, value|
              if key.is_a?(::String) || key.is_a?(::Symbol)
                key = Name.new(key, literal: true)
              end
              [key, value]
            end
          end
        end
      end
    end
  end
end
