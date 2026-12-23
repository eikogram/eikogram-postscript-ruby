# frozen_string_literal: true

module Eikogram
  module Postscript
    # CONTEXT: the state that belongs to one Ractor and is never shared.
    #
    # The gem keeps two kinds of module-level state:
    #
    # - GLOBAL READ-ONLY content (the operator catalogue, the vocabulary
    #   table, the frozen data constants) is built once, deep-frozen with
    #   Ractor.make_shareable and shared with every Ractor.
    # - CONTEXT content lives here: the resources that cannot be frozen for
    #   sharing (the parsanol PARG artifact) and the tables a Ractor builds
    #   for itself.
    #
    # Reach it through +Eikogram::Postscript.context+. A class-level ivar
    # holding any of this would raise Ractor::IsolationError in a worker
    # Ractor.
    class Context
      # The parsanol PARG artifact of this Ractor, or nil until it is
      # loaded. The artifact wraps a native extension object, so it is
      # loaded once per Ractor rather than shared.
      #
      # @api private
      attr_accessor :native_engine_artifact

      def initialize
        @native_engine_artifact = nil
        @vocabulary_table = nil
      end

      # This Ractor's copy of the vocabulary table, or nil. Only a worker
      # Ractor that needs the vocabulary before the main Ractor has built it
      # uses it: the main Ractor publishes its table on Model::Vocabulary.
      #
      # @api private
      attr_accessor :vocabulary_table
    end
  end
end
