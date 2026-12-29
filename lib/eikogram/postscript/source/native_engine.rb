# frozen_string_literal: true

module Eikogram
  module Postscript
    module Source
      # The vendored PostScript grammar (grammars/postscript.json) on the
      # parsanol native engine.
      #
      # parsanol is an optional dependency. It is loaded on first use; a
      # missing, old, or extension-less install raises
      # NativeEngineUnavailable rather than running parsanol's pure-Ruby
      # runtime in its place.
      module NativeEngine
        MINIMUM_VERSION = "1.3.96"
        # GLOBAL READ-ONLY: frozen so that worker Ractors can read the path.
        ARTIFACT = File.expand_path("../../../../grammars/postscript.json",
                                    __dir__).freeze
        ENTRY = "main"

        class << self
          # Whether engine: :native can run here.
          def available?
            artifact
            true
          rescue NativeEngineUnavailable
            false
          end

          # The capture tree for UTF-8 +input+, or nil when the grammar
          # rejects it.
          def parse(input)
            # Loaded first: until parsanol is, Parsanol::ParseFailed is not
            # a constant the rescue below can name.
            grammar = artifact
            begin
              grammar.parse(ENTRY, input)
            rescue SystemStackError
              # Parsanol can exhaust the stack before AstBuilder checks depth.
              raise RecursionLimitError, "native grammar nesting too deep"
            rescue Parsanol::ParseFailed
              nil
            end
          end

          # A native grammar failure in UTF-8 input byte coordinates, or nil
          # on success. Older artifacts expose the same data on the cause.
          def diagnose(input)
            grammar = artifact
            result = if grammar.respond_to?(:parse_with_diagnostics)
                       grammar.parse_with_diagnostics(ENTRY, input)
                     else
                       diagnose_failure(grammar, input)
                     end
            return if result["ok"]

            diagnostic(result)
          rescue SystemStackError
            raise RecursionLimitError, "native grammar nesting too deep"
          end

          # Raises NativeEngineUnavailable unless parsanol +version+ is
          # recent enough and its +native+ extension loaded.
          def check!(version, native:)
            if Gem::Version.new(version) < Gem::Version.new(MINIMUM_VERSION)
              unavailable!("needs parsanol >= #{MINIMUM_VERSION}, " \
                           "found #{version}")
            end
            return if native

            unavailable!("parsanol #{version} has no native extension " \
                         "for this platform")
          end

          private

          def diagnostic(result)
            message = Array(result["message"]).join
            expected = Array(result["expected"])
            expected = message_labels(message) if expected.empty?
            { offset: result["offset"], expected: expected, message: message,
              rule: result["rule"] || ENTRY }
          end

          def diagnose_failure(grammar, input)
            grammar.parse(ENTRY, input)
            { "ok" => true }
          rescue Parsanol::ParseFailed => e
            cause = deepest_cause(e.parse_failure_cause)
            { "ok" => false, "offset" => cause&.position,
              "expected" => cause.respond_to?(:expected) ? cause.expected : [],
              "message" => cause&.message || e.message,
              "rule" => cause.respond_to?(:rule) ? cause.rule : nil }
          end

          def deepest_cause(cause)
            return cause if cause.nil? || cause.children.empty?

            deepest = cause.children.map { |child| deepest_cause(child) }
              .max_by { |child| child.position.to_i }
            deepest.position.to_i >= cause.position.to_i ? deepest : cause
          end

          # Some releases wrap native labels only in Cause#message, leaving
          # the structured expected list empty. Keep the PARG labels verbatim.
          def message_labels(message)
            labels = message[/\AFailed to match: expected one of \[(.*)\]\z/m,
                             1]
            labels ? labels.split(", ") : []
          end

          # The loaded grammar artifact.
          #
          # CONTEXT: per Ractor, never shared. The artifact wraps a native
          # extension object that cannot be deep-frozen for sharing, so each
          # Ractor would load its own; a class-level ivar memo would raise
          # Ractor::IsolationError in a worker Ractor.
          #
          # Loading one is a main Ractor operation for now: parsanol's native
          # loader and Gem::Version keep class-level state that only the main
          # Ractor may touch. Hence +available?+ is false in a worker Ractor,
          # where +engine: :auto+ falls back to the Ruby lexer.
          def artifact
            unless Eikogram::Postscript.main_ractor?
              unavailable!("needs the main Ractor (parsanol's native loader " \
                           "keeps class-level state)")
            end

            context = Eikogram::Postscript.context
            context.native_engine_artifact ||= begin
              load_parsanol
              Parsanol::PARG::Artifact.load(ARTIFACT)
            end
          end

          def load_parsanol
            require "parsanol"
          rescue LoadError
            unavailable!("needs the parsanol gem (>= #{MINIMUM_VERSION}, " \
                         "Ruby >= 3.2)")
          else
            check!(Parsanol::VERSION, native: Parsanol::Native.available?)
          end

          def unavailable!(reason)
            raise NativeEngineUnavailable, "engine: :native #{reason}"
          end
        end
      end
    end
  end
end
