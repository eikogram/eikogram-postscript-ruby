# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Literals
        # Inline dictionary literal: +<< /Key (value) /Num 42 >>+.
        class Dictionary
          attr_reader :entries, :body

          # The runtime stack determines the actual pairs. Keep the entire
          # expression and index simple /key value pairs for static lookup.
          def self.from_body(body)
            entries = {}
            pending_key = nil
            body.each do |node|
              if pending_key
                entries[pending_key] = node
                pending_key = nil
              elsif node.is_a?(Name) && node.literal?
                pending_key = node.value
              end
            end
            new(entries, body)
          end

          def initialize(entries = {}, body = nil)
            @entries = entries.dup.freeze
            @body = body || entries.flat_map do |key, value|
              if key.is_a?(String) || key.is_a?(Symbol)
                key = Name.new(key, literal: true)
              end
              [key, value]
            end
            @body.freeze
            freeze
          end

          def [](key) = @entries[key]
          def key?(key) = @entries.key?(key)
          def each(&block) = @entries.each(&block)

          def accept(visitor, ctx)
            visitor.visit_dictionary(self, ctx)
          end

          def ==(other)
            other.is_a?(Dictionary) && other.body == @body
          end
          alias eql? ==

          def hash
            @body.hash
          end
        end
      end
    end
  end
end
