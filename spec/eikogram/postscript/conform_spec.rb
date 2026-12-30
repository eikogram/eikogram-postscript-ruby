# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "pathname"
require "tmpdir"

RSpec.describe Eikogram::Postscript::Conform do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "program.ps") }

  after { FileUtils.remove_entry(dir) }

  def write(source)
    File.binwrite(path, source)
    path
  end

  describe "namespace" do
    it "names the lens classes under Eikogram::Postscript::Conform" do
      %i[Diagnostic LevelViolation LensCitations LensReport Validation
         Validator].each do |name|
        expect(described_class.const_get(name))
          .to equal(Eikogram::Postscript.const_get(name))
      end
    end
  end

  describe ".validate" do
    {
      "0 0 moveto shfill" => ["level", "postscript.level.operator-available",
                              "postscript-level-1", false],
      "{ unclosed" => ["grammar", "postscript.grammar.syntax",
                       "postscript-level-1", false],
      "mystery_name" => ["unknown-name", "postscript.vocabulary.known-name",
                         "postscript-level-1", true],
    }.each do |source, (kind, requirement, profile, valid)|
      it "renders #{kind} findings for #{source.inspect}" do
        report = described_class.validate(source, level: 1, engine: :ruby)

        expect(report).to be_a(LensCore::Report)
        expect(report.valid).to be(valid)
        expect(report.profile.id).to eq(profile)
        expect(report.diagnostics.first).to have_attributes(
          kind: kind, requirement_id: requirement,
        )
      end
    end

    (1..3).each do |level|
      it "uses the postscript-level-#{level} profile for level #{level}" do
        report = described_class.validate("0 0 moveto", level: level)

        expect(report.profile.id).to eq("postscript-level-#{level}")
        expect(report.valid).to be(true)
      end
    end

    it "takes the level from the %%LanguageLevel header when level is nil" do
      report = described_class.validate("%!PS\n%%LanguageLevel: 2\nshfill")

      expect(report.profile.id).to eq("postscript-level-2")
      expect(report.diagnostics.first.message)
        .to eq("shfill is Level 3; this program targets Level 2")
    end

    it "passes timestamp and engine through to the report" do
      timestamp = Time.at(0).utc
      report = described_class.validate("{ unclosed", level: 1,
                                                      engine: :ruby,
                                                      timestamp: timestamp)

      expect(report.timestamp).to eq(timestamp)
      expect(report.diagnostics.first.context).to include("engine" => "ruby")
    end

    it "returns the same report as Eikogram::Postscript.validate" do
      ["0 0 moveto shfill", "{ unclosed", "mystery_name"].each do |source|
        expect(described_class.validate(source, level: 2))
          .to eq(Eikogram::Postscript.validate(source, level: 2))
      end
    end
  end

  describe ".validate_file" do
    it "validates the bytes of the file at path" do
      write("0 0 moveto shfill\n")

      report = described_class.validate_file(path, level: 1)

      expect(report).to eq(described_class.validate(File.binread(path),
                                                    level: 1))
      expect(report.valid).to be(false)
      expect(report.profile.id).to eq("postscript-level-1")
    end

    it "reads the language level from the file's header" do
      write("%!PS-Adobe-3.0 EPSF-3.0\n%%LanguageLevel: 2\nshfill\n")

      report = described_class.validate_file(path)

      expect(report.profile.id).to eq("postscript-level-2")
      expect(report.diagnostics.first.message)
        .to eq("shfill is Level 3; this program targets Level 2")
    end

    it "accepts an explicit level, engine and timestamp" do
      write("0 0 moveto shfill\n")
      timestamp = Time.at(0).utc

      report = described_class.validate_file(path, level: 3, engine: :ruby,
                                                   timestamp: timestamp)

      expect(report.valid).to be(true)
      expect(report.profile.id).to eq("postscript-level-3")
      expect(report.timestamp).to eq(timestamp)
    end

    it "reads non-UTF-8 bytes without rewriting them" do
      source = "0 0 moveto \xFF\n".b
      write(source)

      report = described_class.validate_file(path, engine: :ruby)

      expect(File.binread(path)).to eq(source)
      expect(report.valid).to be(true)
      expect(report.diagnostics.first.message).to eq("Unknown name: \uFFFD")
    end

    it "accepts a Pathname" do
      write("0 0 moveto\n")

      expect(described_class.validate_file(Pathname.new(path)).valid)
        .to be(true)
    end

    it "raises Errno::ENOENT when the file does not exist" do
      expect { described_class.validate_file(path) }
        .to raise_error(Errno::ENOENT)
    end

    it "is the same entry point as Eikogram::Postscript.validate_file" do
      write("0 0 moveto shfill\n")

      expect(Eikogram::Postscript.validate_file(path, level: 1))
        .to eq(described_class.validate_file(path, level: 1))
    end
  end
end
