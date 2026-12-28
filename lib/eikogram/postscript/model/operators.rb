# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      # PS operator catalogue. Each subclass of Model::Operator registers
      # itself under its keyword. The parser looks keywords up here to
      # decide which class to instantiate.
      #
      # Categories (mirrors PLRM chapter structure):
      # - Stack, Arithmetic, Boolean, Path, Painting, Color,
      #   GraphicsState, Transformations, Dictionary, ControlFlow, Device,
      #   Font, Resource, Container
      module Operators
        autoload :Stack, "eikogram/postscript/model/operators/stack"
        autoload :Arithmetic, "eikogram/postscript/model/operators/arithmetic"
        autoload :Boolean, "eikogram/postscript/model/operators/boolean"
        autoload :Path, "eikogram/postscript/model/operators/path"
        autoload :Painting, "eikogram/postscript/model/operators/painting"
        autoload :Color, "eikogram/postscript/model/operators/color"
        autoload :GraphicsState,
                 "eikogram/postscript/model/operators/graphics_state"
        autoload :Transformations,
                 "eikogram/postscript/model/operators/transformations"
        autoload :Dictionary, "eikogram/postscript/model/operators/dictionary"
        autoload :ControlFlow,
                 "eikogram/postscript/model/operators/control_flow"
        autoload :Device, "eikogram/postscript/model/operators/device"
        autoload :Font, "eikogram/postscript/model/operators/font"
        autoload :Resource, "eikogram/postscript/model/operators/resource"
        autoload :Container, "eikogram/postscript/model/operators/container"

        # The operator catalogue, or nil until the first registration.
        #
        # GLOBAL READ-ONLY: every registration publishes a new catalogue that
        # is deep-frozen with Ractor.make_shareable, so what a Ractor reads is
        # an immutable table shared with every Ractor. Nothing mutates a
        # published catalogue; +register+ replaces it.
        @catalogue = nil

        # What a lookup sees before the first registration.
        EMPTY_CATALOGUE = {}.freeze
        private_constant :EMPTY_CATALOGUE

        class << self
          # @api private Used by Operator subclasses at load time.
          #
          # Registration reaches the main Ractor even when a worker Ractor
          # triggers the autoload of a category: Ruby loads the required file
          # in the main Ractor. Only the main Ractor can publish, since a
          # worker cannot write class ivars.
          def register(keyword, klass)
            unless Eikogram::Postscript.main_ractor?
              raise Error, "registering the #{keyword.inspect} operator " \
                           "publishes the catalogue every Ractor shares, so " \
                           "it belongs in the main Ractor"
            end

            @catalogue = Ractor.make_shareable(
              (@catalogue || {}).merge(keyword => klass),
            )
          end

          # Lookup by PS keyword. Returns nil for unknown keywords.
          def [](keyword)
            catalogue[keyword]
          end

          def registered?(keyword)
            catalogue.key?(keyword)
          end

          def keywords
            catalogue.keys
          end

          # The operator catalogue: PS keyword => operator class.
          #
          # GLOBAL READ-ONLY. Deep-frozen, shareable with every Ractor, and
          # never mutated — +register+ publishes a new catalogue instead.
          # Empty until a category has loaded; +load_all!+ fills it.
          def catalogue
            @catalogue || EMPTY_CATALOGUE
          end

          # Force-load every operator category so the catalogue is fully
          # populated. Call this once before relying on [+]; it is safe to
          # call again, and from any Ractor (the categories load in the main
          # Ractor, which is where each registration is published).
          def load_all!
            constants.each { |c| const_get(c) }
            self
          end
        end
      end

      # Wrapper for operator tokens with no registered class. Carries
      # the original keyword so the visitor can emit a comment / warn.
      class UnknownOperator < Operator
        attr_reader :keyword

        def initialize(keyword:)
          @keyword = keyword
          freeze
        end

        def visit_name = "unknown"

        def self.from_operands(_stack); end
      end

      # A bare name reference resolved to a user-defined procedure via
      # +def+. The renderer descends into +procedure+ with the current
      # context, mirroring how PostScript executes the procedure body.
      class InvokeProcedure < Operator
        attr_reader :name, :procedure

        def initialize(name:, procedure:)
          @name = name
          @procedure = procedure
          freeze
        end

        def visit_name = "invoke_procedure"

        def keyword = name.to_s

        # User-defined procedures have no language level.
        def language_level = nil
      end
    end
  end
end
