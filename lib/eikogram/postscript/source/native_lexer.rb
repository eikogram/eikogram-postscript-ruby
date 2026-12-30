# frozen_string_literal: true

module Eikogram
  module Postscript
    module Source
      # Tokenizes PS source with the vendored PARG grammar on parsanol's
      # native engine: Source.parse(source, engine: :native).
      #
      # The result is the Model::Token stream Lexer produces for the same
      # source: the same types, values (with Lexer's encodings) and 1-based
      # line/column positions counted in bytes. Where the grammar rejects
      # the source, Lexer tokenizes it instead, so errors, and Lexer's
      # tolerance of input the grammar rejects, are Lexer's.
      class NativeLexer
        # Captures that are one token each: capture name => token type.
        WORDS = {
          integer: :number, real: :number, radix: :operator, name: :operator
        }.freeze

        # Composite captures => [open token, close token]. GLOBAL READ-ONLY:
        # deep-frozen so that worker Ractors can read it (a shallow freeze
        # leaves the delimiter pairs unshareable).
        COMPOSITES = Ractor.make_shareable(
          {
            array: [[:array_open, "["], [:array_close, "]"]],
            procedure: [[:proc_open, "{"], [:proc_close, "}"]],
            dictionary: [[:dict_open, "<<"], [:dict_close, ">>"]],
          },
        )

        def self.tokenize(source)
          new(source).tokenize
        end

        def initialize(source)
          @source = source.to_s
          @bytes = @source.b
          @input = Input.new(@bytes)
          @lines = Lines.new(@bytes)
        end

        def tokenize
          tree = NativeEngine.parse(@input.text)
          return Lexer.tokenize(@source) if tree.nil?

          @tokens = []
          walk(tree)
          @tokens.freeze
        end

        private

        # Arrays hold captures in source order; a slice is uncaptured text
        # (whitespace and comments).
        def walk(node)
          case node
          when Array then node.each { |child| walk(child) }
          when Hash then node.each { |kind, value| emit(kind, value) }
          end
        end

        def emit(kind, value)
          if (type = WORDS[kind])
            token(type, word(slice(value)), value)
          elsif (delimiters = COMPOSITES[kind])
            composite(delimiters, value)
          else
            emit_other(kind, value)
          end
        end

        def emit_other(kind, value)
          case kind
          when :literal_name then emit_literal_name(value)
          when :string then emit_string(value)
          when :hex_string then emit_hex_string(value)
          when :dsc then emit_dsc(value)
          end
        end

        def emit_literal_name(value)
          token(:name, word(slice(value).byteslice(1..)), value, literal: true)
        end

        def emit_string(value)
          raw = slice(value).byteslice(1...-1)
          token(:string, Lexer.decode_string(raw), value)
        end

        def emit_hex_string(value)
          raw = slice(value).byteslice(1...-1)
          token(:hexstring, Lexer.decode_hex(raw), value)
        end

        # Lexer reports a DSC comment from after its "%%", in the source's
        # encoding, and reports none for a "%%" that ends the source.
        def emit_dsc(value)
          range = span(value)
          return if range.size == 2 && range.end == @bytes.bytesize

          start = range.begin + 2
          add(:dsc, @source.byteslice(start, range.size - 2).chomp, start)
        end

        def composite((open, close), value)
          add(*open, span(value[:open]).begin)
          walk(value[:items])
          add(*close, span(value[:close]).begin)
        end

        def token(type, text, value, literal: false)
          add(type, text, @input.offset(value.offset), literal: literal)
        end

        def add(type, value, offset, literal: false)
          line, column = @lines.position(offset)
          @tokens << Model::Token.new(type, value, line: line, column: column,
                                                   literal: literal)
          data = @input.inline_data[offset]
          @tokens << data if data
        end

        # The source bytes a capture covers.
        def slice(value)
          range = span(value)
          @bytes.byteslice(range.begin, range.size)
        end

        def span(value)
          start = @input.offset(value.offset)
          start...@input.offset(value.offset + value.to_s.bytesize)
        end

        # Lexer builds word values byte by byte: UTF-8 when ASCII-only,
        # binary otherwise.
        def word(raw)
          raw.ascii_only? ? raw.force_encoding(Encoding::UTF_8) : raw.b
        end

        # The source as parsanol reads it: UTF-8. A source with non-ASCII
        # bytes is read as Latin-1, so every byte is one character whatever
        # the encoding, and offsets are mapped back to source bytes. Shared
        # with Validation::Grammar for native diagnostic coordinates.
        class Input
          attr_reader :text, :inline_data

          def initialize(bytes)
            @inline_data = {}
            bytes = mask_data(bytes) if inline_data_possible?(bytes)
            if bytes.ascii_only?
              @text = bytes.dup.force_encoding(Encoding::UTF_8)
              @widened = []
            else
              latin1 = bytes.dup.force_encoding(Encoding::ISO_8859_1)
              @text = latin1.encode(Encoding::UTF_8)
              @widened = widened_offsets(bytes)
            end
            # The grammar ends comments at LF. Translate CR byte for byte
            # so captures still index the original source, including strings.
            @text.tr!("\r", "\n")
          end

          # The source byte offset of +text+ byte offset +offset+.
          def offset(offset)
            before = @widened.bsearch_index { |at| at >= offset }
            offset - (before || @widened.size)
          end

          private

          def inline_data_possible?(bytes)
            return true if bytes.include?("StartData")

            bytes.include?("currentfile") && bytes.match?(/image|readstring/)
          end

          # The grammar has no inline data state. Hide just the payload
          # bytes from it (also for validation), keeping every byte offset
          # intact. Lines still reads the original source.
          def mask_data(bytes)
            masked = nil
            lexer = Lexer.new(bytes) do |operator_offset, start, token|
              masked ||= bytes.dup
              @inline_data[operator_offset] = token
              length = token.value.bytesize
              masked[start, length] = " " * length
            end
            lexer.tokenize
            masked || bytes
          end

          # Offsets in +text+ of the characters that take two bytes there.
          def widened_offsets(bytes)
            offsets = []
            bytes.each_byte.with_index do |byte, index|
              offsets << (index + offsets.size) if byte >= 0x80
            end
            offsets
          end
        end

        # CR, LF and CRLF end lines. Columns count bytes from 1.
        class Lines
          def initialize(bytes)
            @newlines = []
            bytes.scan(/\r\n?|\n/) do
              @newlines << (Regexp.last_match.end(0) - 1)
            end
          end

          def offset(line, column)
            start = line == 1 ? 0 : @newlines.fetch(line - 2) + 1
            start + column - 1
          end

          def position(offset)
            line = @newlines.bsearch_index do |at|
              at >= offset
            end || @newlines.size
            start = line.zero? ? 0 : @newlines[line - 1] + 1
            [line + 1, offset - start + 1]
          end
        end
      end
    end
  end
end
