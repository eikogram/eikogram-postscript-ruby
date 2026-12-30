# frozen_string_literal: true

module Eikogram
  module Ps
    # The embedded PostScript conformance lens: grammar, language level and
    # vocabulary findings for PostScript/EPS source, rendered as lens_core
    # diagnostics v1.
    #
    # The lens is a read-only view over the typed model: it reads source
    # through +Source+ and the vocabulary through +Model::Vocabulary+. The
    # validation engine and the lens value types are the gem's own, under
    # +Eikogram::Ps+; the constants here name the same objects under
    # the lens namespace.
    module Conform
      Diagnostic = Ps::Diagnostic
      LevelViolation = Ps::LevelViolation
      LensCitations = Ps::LensCitations
      LensReport = Ps::LensReport
      Validation = Ps::Validation
      Validator = Ps::Validator

      class << self
        # Validate PostScript/EPS source and return a +LensCore::Report+.
        #
        # +level+ is the PostScript language level 1..3 the program targets;
        # nil uses the source's own %%LanguageLevel header (Level 3 when
        # absent or outside 1..3). +engine+ is :auto, :ruby or :native.
        # +timestamp+ is caller-supplied and never defaulted.
        def validate(source, level: nil, engine: :auto, timestamp: nil)
          Validator.call(source, level: level, engine: engine,
                                 timestamp: timestamp)
        end

        # Validate the PostScript/EPS file at +path+ and return a
        # +LensCore::Report+. The file is read as bytes, as PostScript source
        # is a byte stream; the arguments are +validate+'s.
        def validate_file(path, level: nil, engine: :auto, timestamp: nil)
          validate(File.binread(path), level: level, engine: engine,
                                       timestamp: timestamp)
        end
      end
    end
  end
end
