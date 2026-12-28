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

    describe "#font_resources" do
      let(:composite) do
        Eikogram::Postscript.parse(<<~PS)
          /Helvetica findfont 12 scalefont setfont
          /Courier [10 0 0 10 0 0] selectfont
          /Composite /Identity-H [ /First /Second ] composefont setfont
        PS
      end

      it "lists fonts, the composite's CMap and its CIDFonts in source order" do
        expected = [
          { name: "Helvetica", category: "Font" },
          { name: "Courier", category: "Font" },
          { name: "Composite", category: "Font" },
          { name: "Identity-H", category: "CMap" },
          { name: "First", category: "CIDFont" },
          { name: "Second", category: "CIDFont" },
        ]
        expect(composite.font_resources.map(&:to_h)).to eq(expected)
        expect(composite.unknown_operators).to be_empty
        expect(composite.body.last.font.operator_keyword).to eq("composefont")
      end

      it "preserves the references through serialization" do
        source = Eikogram::Postscript.serialize(composite)
        reparsed = Eikogram::Postscript.parse(source)
        expect(reparsed.font_resources).to eq(composite.font_resources)
      end

      it "distinguishes categories and lists each named resource once" do
        program = Eikogram::Postscript.parse(<<~PS)
          /Face << >> definefont pop
          /Face << >> definefont pop
          /Face << >> /CIDFont defineresource pop
          /Map /CMap findresource pop
          /Other /Font findresource pop
        PS

        expect(program.font_resources.map(&:to_h)).to contain_exactly(
          { name: "Face", category: "Font" },
          { name: "Face", category: "CIDFont" },
          { name: "Map", category: "CMap" },
          { name: "Other", category: "Font" },
        )
        expect(program.unknown_operators).to be_empty
      end

      it "uses the registration name with a bound font dictionary" do
        program = Eikogram::Postscript.parse(<<~PS)
          /F << /FontType 3 >> def
          /Unrelated /Registered F definefont pop pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Registered", category: "Font" }],
        )
      end

      it "keeps the explicit resource name when the instance is bound" do
        program = Eikogram::Postscript.parse(
          "/D << >> def /Face D /CIDFont defineresource pop",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Face", category: "CIDFont" }],
        )
      end

      it "leaves earlier operands below a bound resource instance" do
        program = Eikogram::Postscript.parse(<<~PS)
          /D 10 dict def
          /Earlier /Face D /CIDFont defineresource pop findfont
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Face", category: "CIDFont" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "keeps the literal font name when selectfont uses a bound size" do
        program = Eikogram::Postscript.parse(
          "/Size 12 def /Helvetica Size selectfont",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" }],
        )
      end

      it "keeps the font name when a size binding shadows scale" do
        program = Eikogram::Postscript.parse(
          "/scale 12 def /Helvetica scale selectfont",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" }],
        )
      end

      it "uses a bound instance that shadows dict inside a procedure" do
        program = Eikogram::Postscript.parse(<<~PS)
          /dict << >> def
          /setup { /Earlier /Face dict /CIDFont defineresource pop findfont } def
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Face", category: "CIDFont" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "keeps outer bindings in a procedure across serialization" do
        program = Eikogram::Postscript.parse(<<~PS)
          /Size 12 def /D << >> def
          /setup { /Helvetica Size selectfont /Face D /CIDFont defineresource pop } def
        PS
        reparsed = Eikogram::Postscript.parse(Eikogram::Postscript.serialize(program))

        expect(reparsed.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" },
           { name: "Face", category: "CIDFont" }],
        )
      end

      it "does not treat a bound font name as a literal reference" do
        program = Eikogram::Postscript.parse(
          "/Face /Helvetica def /Size 12 def /Unrelated Face Size selectfont",
        )

        expect(program.font_resources).to be_empty
      end

      it "keeps an explicit name exchanged with a font dictionary" do
        program = Eikogram::Postscript.parse(<<~PS)
          /setup { << /FontType 42 >> /Inline exch definefont pop } def
          10 dict begin /FontType 3 def currentdict end
          /Built exch definefont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Inline", category: "Font" },
           { name: "Built", category: "Font" }],
        )
      end

      it "keeps the registration name across a re-encoding dictionary" do
        program = Eikogram::Postscript.parse(<<~PS)
          /NewFont /Helvetica findfont dup length dict begin
            { 1 index /FID ne {def} {pop pop} ifelse } forall
            /Encoding ISOLatin1Encoding def
          currentdict end definefont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" },
           { name: "NewFont", category: "Font" }],
        )
      end

      it "keeps the registration name of a direct dictionary copy" do
        program = Eikogram::Postscript.parse(<<~PS)
          /F1 /Helvetica findfont dup length dict copy definefont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" },
           { name: "F1", category: "Font" }],
        )
      end

      it "keeps direct CIDFonts alongside computed descendants and lookups" do
        program = Eikogram::Postscript.parse(<<~PS)
          /Composite /Map [
            /First /Discard pop /Binding load /Child /CIDFont findresource
            /Last dup pop
          ] composefont
        PS

        expect(program.font_resources.map(&:to_h)).to contain_exactly(
          { name: "Composite", category: "Font" },
          { name: "Map", category: "CMap" },
          { name: "First", category: "CIDFont" },
          { name: "Child", category: "CIDFont" },
          { name: "Last", category: "CIDFont" },
        )
      end

      it "keeps non-font resource operators out of the font list" do
        program = Eikogram::Postscript.parse(<<~PS)
          /Other /ProcSet findresource pop
          /Other << >> /Pattern defineresource pop
        PS

        expect(program.font_resources).to be_empty
        expect(program.unknown_operators).to be_empty
      end

      it "walks composite literals without following procedure calls" do
        program = Eikogram::Postscript.parse(<<~PS)
          /setup { (A Font) 12 selectfont } def setup setup
          << /Load { /Inner /CMap findresource } >>
          /Composite /Map [ /Direct /Child /CIDFont findresource ] composefont
        PS

        expect(program.font_resources.map(&:to_h)).to contain_exactly(
          { name: "A Font", category: "Font" },
          { name: "Inner", category: "CMap" },
          { name: "Map", category: "CMap" },
          { name: "Child", category: "CIDFont" },
          { name: "Direct", category: "CIDFont" },
          { name: "Composite", category: "Font" },
        )
      end

      it "ignores missing and computed operands and unrelated names" do
        program = Eikogram::Postscript.parse(
          "findfont pop /Key load 12 selectfont /Unrelated (Text) show",
        )
        expect(program.font_resources).to be_empty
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
