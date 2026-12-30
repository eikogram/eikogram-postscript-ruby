# frozen_string_literal: true

module Eikogram
  module Ps
    autoload :VERSION, "eikogram/ps/version"

    # Per-Ractor state (see Context: Ractor safety)
    autoload :Context, "eikogram/ps/context"

    # Errors
    autoload :Error, "eikogram/ps/errors"
    autoload :ParseError, "eikogram/ps/errors"
    autoload :LexError, "eikogram/ps/errors"
    autoload :SyntaxError, "eikogram/ps/errors"
    autoload :NativeEngineUnavailable, "eikogram/ps/errors"
    autoload :RenderError, "eikogram/ps/errors"
    autoload :StackUnderflowError, "eikogram/ps/errors"
    autoload :UndefinedOperatorError, "eikogram/ps/errors"
    autoload :RecursionLimitError, "eikogram/ps/errors"
    autoload :SizeLimitError, "eikogram/ps/errors"
    autoload :SerializeError, "eikogram/ps/errors"
    autoload :ExitSignal, "eikogram/ps/errors"
    autoload :QuitSignal, "eikogram/ps/errors"

    # General-purpose value types
    autoload :FormatNumber, "eikogram/ps/format_number"
    autoload :Matrix, "eikogram/ps/matrix"
    autoload :Color, "eikogram/ps/color"
    autoload :ColorSpace, "eikogram/ps/color_space"
    autoload :FontEncoding, "eikogram/ps/font_encoding"
    autoload :LevelViolation, "eikogram/ps/level_violation"
    autoload :Diagnostic, "eikogram/ps/diagnostic"

    # PS source-reading layer
    autoload :Source, "eikogram/ps/source"

    # Typed PS domain model
    autoload :Model, "eikogram/ps/model"
    autoload :Validation, "eikogram/ps/validation"
    autoload :Validator, "eikogram/ps/validator"
    autoload :LensReport, "eikogram/ps/lens_report"
    autoload :LensCitations, "eikogram/ps/lens_citations"
    # The embedded conformance lens (grammar, language level, vocabulary)
    autoload :Conform, "eikogram/ps/conform"
    autoload :LiteralFontOperands, "eikogram/ps/literal_font_operands"
    private_constant :LiteralFontOperands
    autoload :FontInventory, "eikogram/ps/font_inventory"
    autoload :Capability, "eikogram/ps/capability"
    Validation.autoload :Report, "eikogram/ps/report"

    # PS source serializer
    autoload :Serializer, "eikogram/ps/serializer"

    # CLI (only loaded when explicitly required or via the +eikogram-ps+
    # executable). Avoids pulling in +thor+ for users who only need
    # the library API.
    autoload :CLI, "eikogram/ps/cli"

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
        store[:eikogram_ps_context] ||= Context.new
      end

      # Whether the caller runs in the main Ractor. Ractor.main? arrived in
      # Ruby 3.4; the comparison works on every supported Ruby.
      def main_ractor?
        Ractor.current == Ractor.main
      end

      # One-shot: PS source string -> +Model::Program+.
      #
      # Example:
      #   program = Eikogram::Ps.parse(ps_source)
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
      #   ps = Eikogram::Ps.serialize(program, eps: true)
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
      #   program = Eikogram::Ps.parse("0 0 moveto shfill")
      #   Eikogram::Ps.level_violations(program, level: 2)
      #   # => [#<struct Eikogram::Ps::LevelViolation
      #          keyword="shfill", level=3>]
      def level_violations(program, level: nil)
        Validation::Levels.violations(program, level: level)
      end

      # Check grammar, language level and unknown names in one report.
      # Auto uses the native engine when available, otherwise Ruby. This is
      # the conformance lens entry point: see Eikogram::Ps::Conform.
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
