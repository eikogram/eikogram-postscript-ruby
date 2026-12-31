# frozen_string_literal: true

module Eikogram
  module Ps
    module Source
      # Comment-aware PS lexer.
      #
      # Distinguishes +#+ line comments from +%+ inside string literals,
      # captures DSC comments (lines beginning with +%%+), and tags every
      # token with its source position (line, column).
      #
      # The legacy Tokenizer stripped comments with a global
      # +gsub(/%[^\n\r]*/, " ")+ before lexing, which corrupted +%+ chars
      # inside string literals. This implementation walks the source as a
      # state machine so +%+ inside (...) or <...> survives.
      class Lexer
        attr_reader :source, :position, :line, :column

        def initialize(source, &on_data)
          @source = source.to_s
          @on_data = on_data
          @reader_scopes = []
          @position = 0
          @line = 1
          @column = 1
          @tokens = []
          @state = :top
        end

        def tokenize
          until eos?
            case @state
            when :top        then scan_top
            when :string     then scan_string_body
            when :hexstring  then scan_hexstring_body
            when :comment    then scan_comment_body
            when :dsc        then scan_dsc_body
            end
          end
          @tokens.freeze
        end

        def self.tokenize(source)
          new(source).tokenize
        end

        # Escapes in a literal string that stand for one character. Any
        # other escaped character stands for itself, except octal digits.
        ESCAPES = {
          "n" => "\n", "r" => "\r", "t" => "\t", "b" => "\b", "f" => "\f",
          "\\" => "\\", "(" => "(", ")" => ")"
        }.freeze

        # The value of a literal string from the bytes between its outer
        # parentheses: escapes expanded, \ddd octal (1-3 digits) taken
        # modulo 256. The value is always ASCII-8BIT: a PostScript string
        # is a sequence of bytes, whatever they contain.
        def self.decode_string(raw)
          value = String.new(encoding: Encoding::BINARY)
          index = 0
          while index < raw.bytesize
            byte = raw.getbyte(index)
            index += 1
            if byte == 92 && index < raw.bytesize # backslash
              index = decode_escape(raw, index, value)
            else
              value << byte
            end
          end
          value
        end

        # Keep the hex digits in ASCII-8BIT. HexLiteral#bytes unpacks them.
        def self.decode_hex(raw)
          raw.b.delete("^0-9a-fA-F")
        end

        def self.decode_escape(raw, index, value)
          char = raw.getbyte(index).chr
          if (replacement = ESCAPES[char])
            value << replacement
            index + 1
          elsif ("0".."7").cover?(char)
            digits = raw.byteslice(index, 3)[/\A[0-7]+/]
            value << (digits.to_i(8) & 0xFF)
            index + digits.bytesize
          else
            value << char
            index + 1
          end
        end
        private_class_method :decode_escape

        private

        def eos? = @position >= @source.bytesize

        def peek(offset = 0)
          @source.getbyte(@position + offset)
        end

        def advance
          byte = @source.getbyte(@position)
          @position += 1
          if byte == 10 || (byte == 13 && peek != 10) # LF, CRLF or lone CR
            @line += 1
            @column = 1
          else
            @column += 1
          end
          byte
        end

        def scan_top
          skip_whitespace and return
          byte = peek
          return if byte.nil?

          char = byte.chr

          case char
          when "%"        then start_dsc_or_comment
          when "("        then start_string
          when "<"
            case peek(1)
            when 60 then emit(:dict_open, "<<")
            when 126 then scan_ascii85
            else start_hexstring
            end
          when ">"        then maybe_close_dict
          when ")"        then unbalanced_paren!
          when "{"        then emit(:proc_open, "{")
          when "}"        then emit(:proc_close, "}")
          when "["        then emit(:array_open, "[")
          when "]"        then emit(:array_close, "]")
          # Deviation, deliberate: a leading backslash also starts a
          # literal name here, while the Guide starts literal names with
          # "/" only (guide: docs/syntax/operators.adoc, "Literal Names";
          # docs/syntax/tokens.adoc lists the delimiters without the
          # backslash, so "\Name" would be an ordinary executable name).
          # It matches the PARG grammar's literal_name rule
          # ("/" / "\\"), and NativeLexer must produce exactly Lexer's
          # tokens. Needs the same grammar change first (issue #26).
          when "/", "\\" then start_name_with_slash
          else
            scan_word_or_number
          end
        end

        def skip_whitespace
          consumed = false
          until eos?
            byte = peek
            break unless whitespace_byte?(byte)

            advance
            consumed = true
          end
          consumed
        end

        # Deviation, deliberate: this set includes VT (0x0B), which the
        # Guide's whitespace list does not (guide: docs/syntax/tokens.adoc,
        # "Whitespace" — only NUL HT LF FF CR SPACE). It matches the PARG
        # grammar's ws rule (eikogram-ps-parg postscript.parg, "VT is
        # included to match the lexer"), and NativeLexer must produce
        # exactly Lexer's tokens; changing one side alone breaks that
        # agreement. Needs the same grammar change first (issue #26).
        def whitespace_byte?(byte)
          byte && [32, 9, 10, 13, 12, 11, 0].include?(byte)
        end

        def start_dsc_or_comment
          advance # consume first %
          # Deviation, deliberate: "%%" is recognised as a DSC comment in
          # any context, while the Guide treats DSC comments as
          # document-level lines (guide: docs/syntax/tokens.adoc,
          # "Comments"). It matches the PARG grammar, which captures
          # dsc_comment inside arrays, procedures and dictionaries like at
          # top level, and NativeLexer must produce exactly Lexer's tokens.
          # Needs the same grammar change first (issue #26).
          if peek == 37 # second %
            advance # consume second %
            @state = :dsc
          else
            @state = :comment
          end
        end

        def scan_dsc_body
          start_pos = @position
          start_line = @line
          start_col = @column
          scan_comment_body
          text = @source.byteslice(start_pos, @position - start_pos)
          @tokens << Model::Token.new(:dsc, text, line: start_line,
                                                  column: start_col)
        end

        def scan_comment_body
          advance until eos? || peek == 10 || peek == 13
          @state = :top
        end

        def start_string
          start_line = @line
          start_col = @column
          advance # consume (
          @string_start = { line: start_line, column: start_col, bytes: "".b }
          @string_depth = 1
          @state = :string
        end

        def scan_string_body
          until eos?
            byte = @source.getbyte(@position)
            advance
            case byte
            when 92 # backslash: kept raw, with the byte it escapes
              @string_start[:bytes] << "\\"
              @string_start[:bytes] << advance unless eos?
            when 40 # (
              @string_depth += 1
              @string_start[:bytes] << "("
            when 41 # )
              @string_depth -= 1
              if @string_depth.zero?
                emit_string
                return
              end
              @string_start[:bytes] << ")"
            else
              @string_start[:bytes] << byte
            end
          end
          raise LexError.new("unterminated string literal",
                             source_position: [@string_start[:line],
                                               @string_start[:column]])
        end

        def emit_string
          value = self.class.decode_string(@string_start[:bytes])
          @tokens << Model::Token.new(:string, value,
                                      line: @string_start[:line], column: @string_start[:column])
          @string_start = nil
          @state = :top
        end

        def scan_ascii85
          line = @line
          column = @column
          advance # <
          advance # ~
          value = String.new(encoding: Encoding::BINARY)
          digits = []
          until eos?
            if peek == 126 && peek(1) == 62 # ~>
              value << ascii85_group(digits) unless digits.empty?
              advance
              advance
              @tokens << Model::Token.new(:string, value, line: line, column: column)
              return
            end
            scan_ascii85_byte(digits, value)
            advance
          end
          raise LexError.new("unterminated ASCII85 string literal",
                             source_position: [line, column])
        end

        def scan_ascii85_byte(digits, value)
          case peek
          when 33..117 # ! through u
            digits << (peek - 33)
            if digits.size == 5
              value << ascii85_group(digits)
              digits.clear
            end
          when 122 # z abbreviates a whole group of four zero bytes
            ascii85_error("misplaced z") unless digits.empty?
            value << "\0\0\0\0"
          else
            ascii85_error("invalid digit") unless whitespace_byte?(peek)
          end
        end

        def ascii85_group(digits)
          length = digits.size - 1
          ascii85_error("incomplete group") if length.zero?
          # Only reject a prefix if even zero padding exceeds 32 bits.
          # Padding with 'u' gives the upper bound, capped at the largest word.
          scale = 85**(5 - digits.size)
          prefix = digits.reduce(0) { |sum, digit| (sum * 85) + digit }
          minimum = prefix * scale
          ascii85_error("group exceeds 32 bits") if minimum > 0xFFFFFFFF
          number = [minimum + scale - 1, 0xFFFFFFFF].min
          [number].pack("N").byteslice(0, length)
        end

        def ascii85_error(message)
          raise LexError.new("#{message} in an ASCII85 string",
                             source_position: [@line, @column])
        end

        def start_hexstring
          start_line = @line
          start_col = @column
          advance # consume <
          @hex_start = { line: start_line, column: start_col, bytes: +"" }
          @state = :hexstring
        end

        # Hex strings hold hex digits and whitespace only (guide:
        # docs/syntax/tokens.adoc, "Hexadecimal Strings"); any other byte
        # is a syntax error, not a character to drop.
        def scan_hexstring_body
          until eos?
            byte = @source.getbyte(@position)
            case byte
            when 62 # >
              advance
              emit_hexstring
              return
            when 32, 9, 10, 13, 12
              advance
            else
              unless hex_digit_byte?(byte)
                raise LexError.new(
                  "invalid hex digit #{byte.chr.inspect} in a hex string",
                  source_position: [@line, @column],
                )
              end
              advance
              @hex_start[:bytes] << byte.chr
            end
          end
          raise LexError.new("unterminated hex string literal",
                             source_position: [@hex_start[:line],
                                               @hex_start[:column]])
        end

        def hex_digit_byte?(byte)
          (48..57).cover?(byte) || (65..70).cover?(byte) || (97..102).cover?(byte)
        end

        def emit_hexstring
          hex = self.class.decode_hex(@hex_start[:bytes])
          @tokens << Model::Token.new(:hexstring, hex,
                                      line: @hex_start[:line], column: @hex_start[:column])
          @hex_start = nil
          @state = :top
        end

        # A ")" outside a string closes nothing. Every other delimiter is
        # consumed above; this one would reach scan_word_or_number, which
        # consumes no delimiter, and the lexer would never advance.
        def unbalanced_paren!
          raise LexError.new("unbalanced ')' outside a string literal",
                             source_position: [@line, @column])
        end

        def maybe_close_dict
          if peek(1) == 62 # >>
            emit(:dict_close, ">>")
          else
            # The Guide has no lone ">" token: ">" closes a hex string,
            # ">>" closes a dictionary; anywhere else it is a syntax
            # error (guide: docs/syntax/tokens.adoc, "Token Delimiters").
            raise LexError.new("unexpected '>'",
                               source_position: [@line, @column])
          end
        end

        def start_name_with_slash
          start_line = @line
          start_col = @column
          advance
          bytes = +""
          until eos?
            byte = peek
            break if byte.nil? || whitespace_byte?(byte) || delimiter_byte?(byte)

            bytes << byte.chr
            advance
          end
          # Deviation, deliberate: "//x" lexes as an empty literal name
          # followed by "/x", while the Guide makes "//name" an
          # immediately evaluated name (guide: docs/syntax/operators.adoc,
          # "Immediately Evaluated Names"; docs/syntax/tokens.adoc). It
          # matches the PARG grammar's literal_name rule ("the name may be
          # empty: '//x' is an empty literal name followed by '/x'"), and
          # NativeLexer must produce exactly Lexer's tokens; Guide shape
          # also needs an immediate flag on Token and Model::Literals::Name
          # first. Needs the same grammar change first (issue #26).
          @tokens << Model::Token.new(:name, bytes, line: start_line,
                                                    column: start_col, literal: true)
        end

        def delimiter_byte?(byte)
          return false unless byte

          char = byte.chr
          "%()<>{}/[]".include?(char)
        end

        def scan_word_or_number
          start_line = @line
          start_col = @column
          bytes = +""
          until eos?
            byte = peek
            break if byte.nil? || whitespace_byte?(byte) || delimiter_byte?(byte)

            bytes << byte.chr
            advance
          end
          emit_word(bytes, start_line, start_col)
        end

        def emit_word(bytes, line, col)
          type =
            if NUMBER_RE.match?(bytes)
              :number
            else
              :operator
            end
          @tokens << Model::Token.new(type, bytes, line: line, column: col)
          @saw_currentfile = true if bytes == "currentfile"
          return unless @reader_scopes.empty? && DATA_READERS.include?(bytes)

          scan_inline_data if @saw_currentfile || bytes == "StartData"
        end

        DATA_READERS = %w[image imagemask colorimage readstring StartData].freeze

        def scan_inline_data
          return unless whitespace_byte?(peek)

          extent = InlineImage.new(@tokens).extent
          return unless extent

          # Only the operator's delimiter is consumed by the scanner. The
          # very first sample may itself be whitespace, NUL or a percent.
          delimiter_length = peek == 13 && peek(1) == 10 ? 2 : 1
          length = inline_data_length(extent, @position + delimiter_length)
          return if length.nil? && extent.is_a?(InlineImage::HexData)

          operator_offset = @position - @tokens.last.value.bytesize
          delimiter_length.times { advance }
          unless length
            kind = @tokens.last.value == "StartData" ? "CFF" : "image"
            raise LexError.new("truncated inline #{kind} data",
                               source_position: [@line, @column])
          end

          data = @source.byteslice(@position, length).b
          token = Model::Token.new(:inline_data, data, line: @line, column: @column)
          @on_data&.call(operator_offset, @position, token)
          @tokens << token
          length.times { advance }
        end

        def inline_data_length(extent, start)
          case extent
          when InlineImage::HexData
            hex_data_length(extent.byte_count, start)
          when :ascii85
            finish = @source.b.index("~>", start)
            finish + 2 - start if finish
          else
            extent if extent <= @source.bytesize - start
          end
        end

        # Only claim a complete payload of hex digits and whitespace.
        # Non-hex separators and short reads leave the text as ordinary
        # tokens so a following drawing command cannot become image data.
        def hex_data_length(byte_count, start)
          remaining = byte_count * 2
          cursor = start
          while (byte = @source.getbyte(cursor))
            cursor += 1
            next if whitespace_byte?(byte)
            return unless hex_digit_byte?(byte)

            remaining -= 1
            return cursor - start if remaining.zero?
          end
          nil
        end

        NUMBER_RE = /\A[-+]?(?:\d+\.\d*|\.\d+|\d+)(?:[eE][-+]?\d+)?\z/

        def emit(type, value)
          # A [ may be a plain mark. Only pair brackets in the AST, after
          # reading payload bytes that may themselves look like delimiters.
          case type
          when :proc_open then @reader_scopes << :proc_close
          when :dict_open then @reader_scopes << :dict_close
          when :proc_close, :dict_close
            @reader_scopes.pop if @reader_scopes.last == type
          end
          @tokens << Model::Token.new(type, value, line: @line, column: @column)
          value.bytesize.times { advance }
        end
      end
    end
  end
end
