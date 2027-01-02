# frozen_string_literal: true

module Eikogram
  module Ps
    # Combines source and model checks, stopping at invalid grammar.
    module Validator
      class << self
        def call(source, level: nil, engine: :auto, timestamp: nil)
          if engine == :auto
            engine = Source::NativeEngine.available? ? :native : :ruby
          end
          report, target = validation_report(source, level, engine)
          LensReport.call(report, level: target, engine: engine,
                                  timestamp: timestamp)
        end

        private

        def validation_report(source, level, engine)
          diagnostics = Validation::Grammar.check(source, engine: engine)
          unless diagnostics.empty?
            return [Validation::Report.new(diagnostics: diagnostics),
                    level || 3]
          end

          tokens = {}.compare_by_identity
          program = Source.parse(source, engine: engine) do |node, token|
            tokens[node] = token
          end
          level = resolved_level(program, level)
          diagnostics = level_diagnostics(program, level)
          diagnostics.concat(vocabulary_diagnostics(program, source, tokens))
          [Validation::Report.new(diagnostics: diagnostics), level]
        end

        def vocabulary_diagnostics(program, source, tokens)
          warnings = []
          lines = nil
          Validation::Vocabulary.each_finding(program) do |node, entry|
            if entry
              lines ||= Source::NativeLexer::Lines.new(source.b)
              warnings << unmodelled_operator(entry, tokens.fetch(node), lines)
            else
              warnings << Diagnostic.new(
                code: :unknown_name, kind: :unknown_name,
                severity: :warning, message: "Unknown name: #{node.keyword}"
              )
            end
          end
          warnings
        end

        def unmodelled_operator(entry, token, lines)
          Diagnostic.new(
            code: :unmodelled_operator, kind: :unmodelled_operator,
            severity: :warning, entry: entry,
            message: "Unmodelled operator: #{entry.keyword} " \
                     "(Level #{entry.level})",
            line: token.line, column: token.column,
            offset: lines.offset(token.line, token.column)
          )
        end

        def resolved_level(program, level)
          return level unless level.nil?

          header = program.header.language_level
          (1..3).cover?(header) ? header : 3
        end

        def level_diagnostics(program, level)
          Validation::Levels.violations(program,
                                        level: level).map do |violation|
            Diagnostic.new(
              code: :level, kind: :level, severity: :error,
              message: "#{violation.keyword} is Level #{violation.level}; " \
                       "this program targets Level #{level}",
              entry: Model::Vocabulary.entry(violation.keyword)
            )
          end
        end
      end
    end
  end
end
