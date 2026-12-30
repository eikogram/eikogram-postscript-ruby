# frozen_string_literal: true

module Eikogram
  module Postscript
    autoload :VERSION, "eikogram/postscript/version"

    # Per-Ractor state (see Context: Ractor safety)
    autoload :Context, "eikogram/postscript/context"

    # Errors
    autoload :Error, "eikogram/postscript/errors"
    autoload :ParseError, "eikogram/postscript/errors"
    autoload :LexError, "eikogram/postscript/errors"
    autoload :SyntaxError, "eikogram/postscript/errors"
    autoload :NativeEngineUnavailable, "eikogram/postscript/errors"
    autoload :RenderError, "eikogram/postscript/errors"
    autoload :StackUnderflowError, "eikogram/postscript/errors"
    autoload :UndefinedOperatorError, "eikogram/postscript/errors"
    autoload :RecursionLimitError, "eikogram/postscript/errors"
    autoload :SizeLimitError, "eikogram/postscript/errors"
    autoload :SerializeError, "eikogram/postscript/errors"
    autoload :ExitSignal, "eikogram/postscript/errors"
    autoload :QuitSignal, "eikogram/postscript/errors"

    # General-purpose value types
    autoload :FormatNumber, "eikogram/postscript/format_number"
    autoload :Matrix, "eikogram/postscript/matrix"
    autoload :Color, "eikogram/postscript/color"
    autoload :ColorSpace, "eikogram/postscript/color_space"
    autoload :FontEncoding, "eikogram/postscript/font_encoding"
    autoload :LevelViolation, "eikogram/postscript/level_violation"
    autoload :Diagnostic, "eikogram/postscript/diagnostic"

    # PS source-reading layer
    autoload :Source, "eikogram/postscript/source"

    # Typed PS domain model
    autoload :Model, "eikogram/postscript/model"
    autoload :Validation, "eikogram/postscript/validation"
    autoload :Validator, "eikogram/postscript/validator"
    autoload :LensReport, "eikogram/postscript/lens_report"
    autoload :LensCitations, "eikogram/postscript/lens_citations"
    # The embedded conformance lens (grammar, language level, vocabulary)
    autoload :Conform, "eikogram/postscript/conform"
    autoload :LiteralFontOperands, "eikogram/postscript/literal_font_operands"
    private_constant :LiteralFontOperands
    autoload :FontInventory, "eikogram/postscript/font_inventory"
    autoload :Capability, "eikogram/postscript/capability"
    Validation.autoload :Report, "eikogram/postscript/report"

    # PS source serializer
    autoload :Serializer, "eikogram/postscript/serializer"

    # CLI (only loaded when explicitly required or via the +eikogram-postscript+
    # executable). Avoids pulling in +thor+ for users who only need
    # the library API.
    autoload :CLI, "eikogram/postscript/cli"

    class << self
      # The context of the current Ractor: per Ractor, never shared.
      #
      # Ractor-local storage (Ractor.current[] on Ruby 3.4+, Thread.current[]
      # before that) behind an explicit Context class. Global read-only
      # content — the operator catalogue, the vocabulary table, the frozen
      # data constants — is not stored here: it is deep-frozen with
      # Ractor.make_shareable and shared with every Ractor.
      def context
        store = Ractor.current
        store = Thread.current unless store.respond_to?(:[])
        store[:eikogram_postscript_context] ||= Context.new
      end

      # Whether the caller runs in the main Ractor. Ractor.main? arrived in
      # Ruby 3.4; the comparison works on every supported Ruby.
      def main_ractor?
        Ractor.current == Ractor.main
      end

      # One-shot: PS source string -> +Model::Program+.
      #
      # Example:
      #   program = Eikogram::Postscript.parse(ps_source)
      #   program.body.each { |node| puts node.class }
      #
      # +engine: :native+ tokenizes on parsanol's native engine (needs the
      # optional parsanol gem); see Source.
      def parse(source, engine: :ruby)
        Source.parse(source, engine: engine)
      end

      # One-shot: +Model::Program+ -> PS source string.
      #
      # Example:
      #   ps = Eikogram::Postscript.serialize(program, eps: true)
      def serialize(program, **opts)
        Serializer.call(program, **opts)
      end

      # One-shot: +Model::Program+ -> array of +LevelViolation+, one per
      # operator that needs a newer language level than +level+. Reports
      # and never raises for a parsed program; see Validation::Levels for
      # how the level is chosen when +level:+ is nil. An explicit level
      # outside 1..3 raises ArgumentError.
      #
      # Example:
      #   program = Eikogram::Postscript.parse("0 0 moveto shfill")
      #   Eikogram::Postscript.level_violations(program, level: 2)
      #   # => [#<struct Eikogram::Postscript::LevelViolation
      #          keyword="shfill", level=3>]
      def level_violations(program, level: nil)
        Validation::Levels.violations(program, level: level)
      end

      # Check grammar, language level and unknown names in one report.
      # Auto uses the native engine when available, otherwise Ruby. This is
      # the conformance lens entry point: see Eikogram::Postscript::Conform.
      def validate(source, level: nil, engine: :auto, timestamp: nil)
        Conform.validate(source, level: level, engine: engine,
                                 timestamp: timestamp)
      end

      # Check the PostScript/EPS file at +path+ with the conformance lens.
      # The file is read as bytes; the arguments are +validate+'s.
      def validate_file(path, level: nil, engine: :auto, timestamp: nil)
        Conform.validate_file(path, level: level, engine: engine,
                                    timestamp: timestamp)
      end

      # One-shot: PS source string -> array of +Model::Token+.
      # Useful for debugging or building alternative parsers.
      def tokenize(source, engine: :ruby)
        Source.tokenize(source, engine: engine)
      end
    end
  end
end
