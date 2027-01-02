# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Ps::Validator do
  def validate(source, **options)
    Eikogram::Ps.validate(source, engine: :ruby, **options)
  end

  engines = %i[ruby native]
  ["<~87cURD]i,~> show", "<~z~> show", "<~~> pop"].each do |source|
    it "validates #{source.inspect} with the default engine" do
      expect(Eikogram::Ps.validate(source).diagnostics).to be_empty
    end

    engines.each do |engine|
      it "validates #{source.inspect} with the #{engine} engine" do
        skip "parsanol native engine unavailable" if engine == :native &&
          !Eikogram::Ps::Source::NativeEngine.available?

        report = Eikogram::Ps.validate(source, engine: engine)
        expect(report.diagnostics).to be_empty
      end
    end
  end

  it "reports a level error with its keyword, required level and target" do
    report = validate("0 0 moveto shfill", level: 1)

    expect(report).to be_a(LensCore::Report)
    expect(report.valid).to be(false)
    expect(report.diagnostics.size).to eq(1)
    expect(report.diagnostics.find(&:error?).to_h).to include(
      "kind" => "level", "severity" => "error",
      "message" => "shfill is Level 3; this program targets Level 1",
      "context" => { "keyword" => "shfill", "required_level" => 3,
                     "target_level" => 1 }
    )
  end

  it "accepts Level 3 operators at Level 3" do
    report = validate("0 0 moveto shfill", level: 3)

    expect(report.valid).to be(true)
    expect(report.diagnostics).to be_empty
    expect(report.profile.id).to eq("postscript-level-3")
  end

  it "uses the declared language level in its message" do
    report = validate("%!PS\n%%LanguageLevel: 2\nshfill")

    expect(report.profile.id).to eq("postscript-level-2")
    expect(report.diagnostics.select(&:error?).map(&:message)).to eq(
      ["shfill is Level 3; this program targets Level 2"],
    )
  end

  it "lets an explicit level override the header" do
    report = validate("%!PS\n%%LanguageLevel: 2\nshfill", level: 1)

    expect(report.diagnostics.find(&:error?).message)
      .to end_with("targets Level 1")
    expect(validate("%!PS\n%%LanguageLevel: 1\nshfill",
                    level: 3).valid).to be(true)
  end

  [nil, 0, 4].each do |header|
    it "defaults to Level 3 with header #{header.inspect}" do
      source = header ? "%!PS\n%%LanguageLevel: #{header}\nshfill" : "shfill"

      report = validate(source)
      expect(report.diagnostics).to be_empty
      expect(report.profile.id).to eq("postscript-level-3")
    end
  end

  [0, 4, "2"].each do |level|
    it "rejects explicit level #{level.inspect}" do
      expect do
        validate("", level: level)
      end.to raise_error(ArgumentError, /level must/)
    end
  end

  it "returns only grammar diagnostics without running model checks" do
    levels = Eikogram::Ps::Validation::Levels
    vocabulary = Eikogram::Ps::Validation::Vocabulary
    allow(levels).to receive(:violations)
    allow(vocabulary).to receive(:each_finding).and_call_original
    token = Eikogram::Ps.tokenize("{ unclosed", engine: :ruby).first
    report = validate("{ unclosed", level: 1)

    expect(levels).not_to have_received(:violations)
    expect(vocabulary).not_to have_received(:each_finding)

    expect(report.diagnostics.size).to eq(1)
    expect(report.diagnostics.find(&:error?).to_h).to include(
      "kind" => "grammar", "severity" => "error",
      "context" => include("line" => token.line, "column" => token.column,
                           "offset" => token.column - 1, "engine" => "ruby")
    )
  end

  it "warns once about an unmodelled vocabulary operator at its token" do
    report = validate("[1 2] aload")

    expect(report.valid).to be(true)
    expect(report.diagnostics).to contain_exactly(
      have_attributes(
        kind: "unmodelled-operator", severity: "warning",
        context: { "keyword" => "aload", "required_level" => 1,
                   "line" => 1, "column" => 7, "offset" => 6 }
      ),
    )
  end

  it "distinguishes nested operator occurrences from unknown names" do
    report = validate("mystery_name\r\n{ aload aload }")

    expect(report.diagnostics.map(&:kind))
      .to eq(%w[unknown-name unmodelled-operator unmodelled-operator])
    contexts = report.diagnostics.drop(1).map(&:context)
    expect(contexts).to match(
      [
        include("line" => 2, "column" => 3, "offset" => 16),
        include("line" => 2, "column" => 9, "offset" => 22),
      ],
    )
  end

  it "reports unknown names as warnings that do not invalidate the report" do
    report = validate("mystery_name")

    expect(report.valid).to be(true)
    expect(report.diagnostics.size).to eq(1)
    expect(report.diagnostics.find(&:warning?).to_h).to include(
      "kind" => "unknown-name", "severity" => "warning",
      "context" => { "keyword" => "mystery_name" }
    )
    expect(report.diagnostics.find(&:warning?).message)
      .to include("mystery_name")
  end

  it "combines level errors and unknown-name warnings" do
    report = validate("shfill mystery_name", level: 1)

    expect(report.diagnostics.select(&:error?).map(&:kind)).to eq(["level"])
    expect(report.diagnostics.select(&:warning?).map(&:kind))
      .to eq(["unknown-name"])
  end

  it "recognizes defined names" do
    expect(validate("/p { 1 } def p /x 5 def x").diagnostics).to be_empty
  end

  it "falls back to Ruby by default when native is unavailable" do
    native_engine = Eikogram::Ps::Source::NativeEngine
    native_lexer = Eikogram::Ps::Source::NativeLexer
    allow(native_engine).to receive(:available?).and_return(false)
    allow(native_lexer).to receive(:tokenize).and_call_original

    expect(Eikogram::Ps.validate("0 0 moveto").valid).to be(true)
    expect(native_lexer).not_to have_received(:tokenize)
  end

  it "selects native for both grammar and model parsing when available" do
    native_engine = Eikogram::Ps::Source::NativeEngine
    native_lexer = Eikogram::Ps::Source::NativeLexer
    grammar = Eikogram::Ps::Validation::Grammar
    allow(native_engine).to receive(:available?).and_return(true)
    allow(grammar).to receive(:check)
      .with("shfill", engine: :native).and_return([])
    allow(native_lexer).to receive(:tokenize)
      .with("shfill").and_return(Eikogram::Ps.tokenize("shfill"))

    report = Eikogram::Ps.validate("shfill", level: 1)
    expect(report.diagnostics.first.kind).to eq("level")
    expect(grammar).to have_received(:check)
      .with("shfill", engine: :native).once
    expect(native_lexer).to have_received(:tokenize).with("shfill").once
  end

  it "honors explicit Ruby without probing native availability" do
    native_engine = Eikogram::Ps::Source::NativeEngine
    allow(native_engine).to receive(:available?).and_call_original

    expect(validate("").valid).to be(true)
    expect(native_engine).not_to have_received(:available?)
  end

  it "raises when an explicitly requested native engine is unavailable" do
    native_engine = Eikogram::Ps::Source::NativeEngine
    unavailable = Eikogram::Ps::NativeEngineUnavailable
    allow(native_engine).to receive(:parse)
      .and_raise(unavailable, "native unavailable")

    expect { Eikogram::Ps.validate("shfill", engine: :native) }
      .to raise_error(unavailable)
  end

  it "rejects unknown engines" do
    expect { Eikogram::Ps.validate("", engine: :invalid) }
      .to raise_error(ArgumentError, /unknown engine/)
  end
end
