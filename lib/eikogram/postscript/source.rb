# frozen_string_literal: true

module Eikogram
  module Postscript
    # Source-reading layer: PS source text -> Model::Program.
    #
    # Lexer produces an array of Model::Token; AstBuilder walks tokens and
    # emits a typed Model::Program. Errors are raised as Eikogram::Postscript::LexError
    # and Eikogram::Postscript::SyntaxError respectively.
    #
    # +engine:+ picks the tokenizer: +:ruby+ (the default) is Lexer;
    # +:native+ is NativeLexer, the PARG grammar on parsanol's native
    # engine, which needs the optional parsanol gem and produces the same
    # tokens.
    module Source
      autoload :Lexer, "eikogram/postscript/source/lexer"
      autoload :InlineImage, "eikogram/postscript/source/inline_image"
      autoload :StartDataBindings,
               "eikogram/postscript/source/start_data_bindings"
      autoload :NativeLexer, "eikogram/postscript/source/native_lexer"
      autoload :NativeEngine, "eikogram/postscript/source/native_engine"
      autoload :AstBuilder, "eikogram/postscript/source/ast_builder"
      autoload :OperandStack, "eikogram/postscript/source/operand_stack"

      ENGINES = %i[ruby native].freeze

      module_function

      def finite_float(value)
        number = value.to_f
        raise SyntaxError, "numeric operand out of range" unless number.finite?

        number
      end

      # One-shot convenience: PS source -> Model::Program.
      def parse(source, engine: :ruby)
        AstBuilder.build(tokenize(source, engine: engine))
      end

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
