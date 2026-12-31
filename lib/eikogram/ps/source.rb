# frozen_string_literal: true

module Eikogram
  module Ps
    # Source-reading layer: PS source text -> Model::Program.
    #
    # Lexer produces an array of Model::Token; AstBuilder walks tokens and
    # emits a typed Model::Program. Errors are raised as Eikogram::Ps::LexError
    # and Eikogram::Ps::SyntaxError respectively.
    #
    # +engine:+ picks the tokenizer: +:ruby+ (the default) is Lexer;
    # +:native+ is NativeLexer, the PARG grammar on parsanol's native
    # engine, which needs the optional parsanol gem and produces the same
    # tokens.
    module Source
      autoload :Lexer, "eikogram/ps/source/lexer"
      autoload :InlineImage, "eikogram/ps/source/inline_image"
      autoload :NativeLexer, "eikogram/ps/source/native_lexer"
      autoload :NativeEngine, "eikogram/ps/source/native_engine"
      autoload :AstBuilder, "eikogram/ps/source/ast_builder"
      autoload :OperandStack, "eikogram/ps/source/operand_stack"

      ENGINES = %i[ruby native].freeze

      module_function

      def finite_float(value)
        number = value.to_f
        raise SyntaxError, "numeric operand out of range" unless number.finite?

        number
      end

      # One-shot convenience: PS source -> Model::Program.
      # Grammar validation requests diagnostics for incomplete array literals.
      # Program parsing also admits brackets executed as plain marks.
      def parse(source, engine: :ruby, strict_arrays: false)
        tokens = tokenize(mask_preamble(source.to_s), engine: engine)
        AstBuilder.build(tokens, strict_arrays: strict_arrays)
      end

      # Only consume printer controls and complete PJL lines. A %!PS comment
      # after executable PostScript does not start a new document.
      PREAMBLE = /\A(?:
        [\x00\x04\s] |
        \xEF\xBB\xBF |
        \e%-12345X |
        @PJL\b[^\r\n]*[\r\n]
      )+(?=%!PS)/xn

      # Preserve byte columns and line numbers for both lexers.
      def mask_preamble(source)
        return source if source.start_with?("%")

        bytes = source.b
        prefix = bytes[PREAMBLE]
        return source unless prefix

        bytes[0, prefix.bytesize] = prefix.tr("^\r\n", " ")
        bytes.force_encoding(source.encoding)
      end
      private_class_method :mask_preamble

      # PS source -> array of Model::Token.
      def tokenize(source, engine: :ruby)
        case engine
        when :ruby then Lexer.tokenize(source)
        when :native then NativeLexer.tokenize(source)
        else
          raise ArgumentError,
                "unknown engine #{engine.inspect} " \
                "(use one of #{ENGINES.inspect})"
        end
      end
    end
  end
end
