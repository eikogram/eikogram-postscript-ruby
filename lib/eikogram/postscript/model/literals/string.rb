# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Literals
        # Parenthesized string literal: +(foo bar baz)+.
        #
        # A PostScript string is a sequence of bytes. The lexers give
        # #value as an ASCII-8BIT string; #bytes is always that binary
        # form, and #text reads it as UTF-8 when the bytes allow it.
        # Equality and hashing go by bytes, so the encoding a caller
        # passed in does not matter. #value is a frozen copy of what the
        # caller passed, so later changes to that string cannot make
        # #value and #bytes disagree.
        class StringLiteral
          include StringBytes

          attr_reader :value, :bytes

          def initialize(value)
            @value = value.to_s.dup.freeze
            @bytes = @value.b.freeze
            freeze
          end

          def accept(visitor, ctx)
            visitor.visit_string_literal(self, ctx)
          end

          def ascii_only?
            bytes.ascii_only?
          end

          # The bytes as a frozen UTF-8 string, or nil when they are not
          # valid UTF-8.
          def text
            utf8 = bytes.dup.force_encoding(Encoding::UTF_8)
            utf8.freeze if utf8.valid_encoding?
          end

          def ==(other)
            other.is_a?(StringLiteral) && other.bytes == bytes
          end
          alias eql? ==

          def hash
            bytes.hash
          end
        end
      end
    end
  end
end
