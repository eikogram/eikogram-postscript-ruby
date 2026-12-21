# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"

RSpec.describe Eikogram::Postscript::Model do
  let(:lib) { File.expand_path("../../../lib", __dir__) }

  # A child process checks cold autoloads because the suite preloads operators.
  it "autoloads procedure calls and unknown operators" do
    output, = Open3.capture2e(
      RbConfig.ruby, "-I", lib, "-reikogram/postscript", "-e",
      "print Eikogram::Postscript::Model::InvokeProcedure, ' ', " \
      "Eikogram::Postscript::Model::UnknownOperator"
    )
    expect(output).to eq(
      "Eikogram::Postscript::Model::InvokeProcedure Eikogram::Postscript::Model::UnknownOperator",
    )
  end

  describe Eikogram::Postscript::Model::Program do
    it "defaults to an empty read-only DSC comment list" do
      comments = described_class.new.dsc_comments

      expect(comments).to eq([])
      expect(comments).to be_frozen
    end

    it "copies and freezes DSC comments and their text" do
      text = +"%%Title: Example"
      comment = described_class::DscComment.new(text: text, body_index: 0)
      comments = [comment]
      program = described_class.new(dsc_comments: comments)
      text.replace("changed")
      comments.clear

      expect(program.dsc_comments).to eq([comment])
      expect(program.dsc_comments).to be_frozen
      expect(comment).to be_frozen
      expect(comment.text).to eq("%%Title: Example")
      expect(comment.text).to be_frozen
      expect(comment.body_index).to eq(0)
    end

    it "preserves DSC comments when copying or extending the program" do
      program = Eikogram::Postscript.parse("%%Title: Example\n1")
      copies = [program.with, program.append(program.body.first),
                program.concat(program.body)]

      copies.each do |copy|
        expect(copy.dsc_comments).to eq(program.dsc_comments)
        expect(copy.dsc_comments).to be_frozen
      end
    end

    describe "#unknown_operators" do
      it "returns an empty hash for an empty program" do
        expect(described_class.new.unknown_operators).to eq({})
      end

      it "counts unknown keywords and ignores operators and literal values" do
        program = Eikogram::Postscript.parse(
          "mystery mystery other /mystery (other) 1 2 add",
        )

        expect(program.unknown_operators).to eq("mystery" => 2, "other" => 1)
      end

      it "walks nested procedures, arrays and dictionary values" do
        program = Eikogram::Postscript.parse(
          "mystery { mystery [other << /Value { mystery } >>] }",
        )

        expect(program.unknown_operators).to eq("mystery" => 3, "other" => 1)
      end

      it "walks dictionary keys as well as values" do
        unknown = Eikogram::Postscript::Model::UnknownOperator.new(
          keyword: "mystery",
        )
        dictionary = Eikogram::Postscript::Model::Literals::Dictionary.new(
          unknown => unknown,
        )
        program = described_class.new(body: [dictionary])

        expect(program.unknown_operators).to eq("mystery" => 2)
      end

      it "counts a procedure definition once regardless of calls" do
        program = Eikogram::Postscript.parse(
          "/example { mystery } def example example",
        )

        expect(program.unknown_operators).to eq("mystery" => 1)
      end

      it "does not consume the body or retain counts between calls" do
        program = Eikogram::Postscript.parse("mystery")
        program.unknown_operators.clear

        expect(program.unknown_operators).to eq("mystery" => 1)
        expect(program.body.length).to eq(1)
      end
    end
  end
end
