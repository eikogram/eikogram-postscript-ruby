#!/usr/bin/env ruby
# frozen_string_literal: true

# Measures the shipped PostScript language-level profiles from the library
# itself.
#
# Output is deterministic JSON (no timestamps, sorted keys). The committed
# data/conformance_metrics.json is this script's output; the spec suite fails
# when the committed file and a fresh measurement differ.
#
# Measures, per shipped profile (postscript-level-1, -2, -3):
#
#   rules                The operator vocabulary entries in
#                        Eikogram::Postscript::Model::Vocabulary the lens
#                        checks: the vocabulary rule admits each known name
#                        and the level rule checks each operator's language
#                        level.
#   registered           Vocabulary entries whose language level is recorded,
#                        so the level check can flag them above the target
#                        level.
#   fixtures             Expected-verdict validation fixtures under
#                        spec/fixtures/conform/profiles/<profile>: none
#                        shipped, so null.
#   available_operators  Vocabulary operators at or below the target level.
#   restricted_operators Vocabulary operators above the target level.

require "json"
require_relative "../lib/eikogram/postscript"

module ConformanceMetrics
  ROOT = File.expand_path("..", __dir__).freeze
  SCHEMA = 1
  SOURCE = "https://github.com/eikogram/eikogram-postscript-ruby"
  PROFILES = {
    "postscript-level-1" => 1,
    "postscript-level-2" => 2,
    "postscript-level-3" => 3,
  }.freeze

  DEFINITIONS = {
    "rules" => "Declared requirement rules of the profile: the operator " \
               "vocabulary entries in " \
               "Eikogram::Postscript::Model::Vocabulary, which the " \
               "vocabulary rule admits as known names and the level rule " \
               "checks for the target language level.",
    "registered_percent" => "Percentage of the profile's declared " \
                            "requirement rules whose language level is " \
                            "recorded in the vocabulary, so the level check " \
                            "can flag the operator when it is above the " \
                            "target level.",
    "fixture_pass_percent" => "Percentage of the profile's validation " \
                              "fixtures under spec/fixtures/conform/" \
                              "profiles that receive the expected verdict: " \
                              "a valid fixture validates with no errors, " \
                              "an invalid fixture validates with at least " \
                              "one error. Null when the profile ships no " \
                              "fixture corpus.",
    "available_operators" => "Vocabulary operators whose recorded language " \
                             "level is at or below the profile's target " \
                             "language level.",
    "restricted_operators" => "Vocabulary operators whose recorded language " \
                              "level is above the profile's target language " \
                              "level; the level check reports them when they " \
                              "appear in a program targeting this level.",
  }.freeze

  module_function

  def build
    {
      "schema" => SCHEMA,
      "source" => SOURCE,
      "generated_by" => "script/conformance_metrics.rb",
      "definitions" => DEFINITIONS,
      "profiles" => PROFILES.map { |name, level| measure(name, level) },
    }
  end

  def measure(name, level)
    vocabulary = vocabulary_levels
    registered = vocabulary.count do |_, operator_level|
      operator_level.is_a?(Integer)
    end
    available = vocabulary.count do |_, operator_level|
      operator_level.is_a?(Integer) && operator_level <= level
    end
    {
      "profile" => name,
      "description" => "PostScript language level #{level}",
      "specification" => Eikogram::Postscript::LensCitations::PLRM_URI,
      "rules" => vocabulary.size,
      "registered" => registered,
      "registered_percent" => percent(registered, vocabulary.size),
      "fixtures" => nil,
      "available_operators" => available,
      "restricted_operators" => vocabulary.size - available,
    }
  end

  def vocabulary_levels
    @vocabulary_levels ||= Eikogram::Postscript::Model::Vocabulary.keywords
      .to_h do |keyword|
        [keyword, Eikogram::Postscript::Model::Vocabulary.level(keyword)]
      end
  end

  def percent(part, whole)
    return 0.0 if whole.zero?

    (100.0 * part / whole).round(1)
  end

  def canonical(value)
    case value
    when Hash then value.keys.sort.to_h { |key| [key, canonical(value[key])] }
    when Array then value.map { |item| canonical(item) }
    else value
    end
  end

  def json
    @json ||= "#{JSON.pretty_generate(canonical(build))}\n"
  end
end

if $PROGRAM_NAME == __FILE__
  File.write(ARGV.fetch(0), ConformanceMetrics.json) if ARGV[0]
  puts ConformanceMetrics.json unless ARGV[0]
end
