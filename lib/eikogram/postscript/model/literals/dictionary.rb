# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Literals
        # Inline dictionary literal: +<< /Key (value) /Num 42 >>+.
        class Dictionary
          attr_reader :entries

          def initialize(entries = {}, source_size = entries.size * 2)
            @entries = entries.dup.freeze
            @paired = source_size == entries.size * 2
            freeze
          end

          # False if the parser dropped extra operands or repeated keys.
          def paired? = @paired

          def [](key) = @entries[key]
          def key?(key) = @entries.key?(key)
          def each(&block) = @entries.each(&block)

          def accept(visitor, ctx)
            visitor.visit_dictionary(self, ctx)
          end

          def ==(other)
            other.is_a?(Dictionary) && other.entries == @entries
          end
          alias eql? ==

          def hash
            @entries.hash
          end
        end
      end
    end
  end
end
