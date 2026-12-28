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

      {
        "named" => "/D 10 dict def D begin /FontType 3 def end /Face D",
        "retained" => "/Face 10 dict dup begin /FontType 3 def end",
        "returned" => "/Face 10 dict begin /FontType 3 def currentdict end",
        "exchanged" => "<< /FontType 3 >> /Face exch",
      }.each do |form, operands|
        it "lists a definefont registration with the dictionary #{form}" do
          program = Eikogram::Postscript.parse(<<~PS)
            /Before findfont pop
            /Earlier #{operands} definefont pop
            /After findfont pop
          PS
          expect(program.font_resources.map(&:to_a)).to eq(
            [%w[Before Font], %w[Face Font], %w[After Font]],
          )
        end
      end

      it "keeps procedure registrations separate from inventory metadata" do
        program = Eikogram::Postscript.parse(<<~PS)
          %%DocumentNeededResources: font Needed
          /setup {
            /D << /FontName /Internal /FontType 3 >> def
            /Registered D definefont pop
          } def
          /Outside D definefont pop
        PS
        expect(program.font_resources.map(&:to_a)).to eq([%w[Registered Font]])
      end

      it "does not treat unresolved dictionaries as registrations" do
        program = Eikogram::Postscript.parse(<<~PS)
          /D << >> def
          /Earlier /Face unbound definefont pop
          /Other /Face exch definefont pop
        PS
        expect(program.font_resources).to be_empty
      end

      {
        "exch" => "<< >> /Face exch /CIDFont defineresource pop",
        "dup" => "/Face dup 12 selectfont /CIDFont findresource pop",
        "a bound scale" => "/size 12 def /Earlier /Helvetica size selectfont",
        "a bound dictionary" => "/D << >> def /F D /CIDFont defineresource",
        "a bound name" => "/face /Helvetica def /Earlier face 12 selectfont",
        "a bound array" => "/kids [/A] def /Earlier /C /M kids composefont",
        "a copied value" => "/A /B 1 copy pop pop findfont pop",
        "a copied scale" => "/A 12 /B 1 copy pop pop selectfont",
        "an intervening untyped operator" => "/Earlier flush findfont pop",
        "a procedure call" => "/p {} def /Earlier p findfont pop",
        "a computed matrix" => "/Earlier [2 3 mul 0 0 6 0 0] selectfont",
      }.each do |form, source|
        it "omits names obscured by #{form}" do
          expect(Eikogram::Postscript.parse(source).font_resources).to be_empty
        end
      end

      it "does not carry an earlier name across setfont" do
        program = Eikogram::Postscript.parse(
          "/Earlier /Helvetica findfont setfont findfont pop",
        )
        expect(program.font_resources.map(&:to_a)).to eq([%w[Helvetica Font]])
      end

      it "keeps only the explicit lookups before array astore" do
        program = Eikogram::Postscript.parse(<<~PS)
          /C /Identity-H /CMap findresource /X /CIDFont findresource
          1 array astore composefont pop
        PS
        expect(program.font_resources.map(&:to_a)).to eq(
          [%w[Identity-H CMap], %w[X CIDFont]],
        )
      end

      it "lists a composite with direct CMap and CIDFont lookups" do
        program = Eikogram::Postscript.parse(<<~PS)
          /Comp /Identity-H /CMap findresource
          [ /Kozuka /CIDFont findresource ] composefont pop
        PS
        expect(program.font_resources.map(&:to_a)).to eq(
          [%w[Comp Font], %w[Identity-H CMap], %w[Kozuka CIDFont]],
        )
      end

      it "lists literal and looked-up descendants in array order" do
        program = Eikogram::Postscript.parse(<<~PS)
          /Comp /Identity-H [ /A /B /CIDFont findresource ] composefont pop
        PS
        expect(program.font_resources.map(&:to_a)).to eq(
          [%w[Comp Font], %w[Identity-H CMap], %w[A CIDFont], %w[B CIDFont]],
        )
      end

      it "keeps earlier lookups in place when a composite repeats them" do
        program = Eikogram::Postscript.parse(<<~PS)
          /A /CIDFont findresource pop
          /Comp /Map /CMap findresource
          [ /A /CIDFont findresource (B) /C /CIDFont findresource ] composefont
        PS
        expect(program.font_resources.map(&:to_a)).to eq(
          [%w[A CIDFont], %w[Comp Font], %w[Map CMap], %w[B CIDFont],
           %w[C CIDFont]],
        )
      end

      it "does not reinterpret a different lookup category as a CIDFont" do
        program = Eikogram::Postscript.parse(
          "/Comp /Map [/Child /CMap findresource] composefont pop",
        )
        expect(program.font_resources.map(&:to_a)).to eq([%w[Child CMap]])
      end

      it "registers a literal CIDFont name with currentdict end" do
        program = Eikogram::Postscript.parse(<<~PS)
          /Earlier 20 dict begin /CIDFontType 0 def
          /MyCID currentdict end /CIDFont defineresource pop
        PS
        expect(program.font_resources.map(&:to_a)).to eq([%w[MyCID CIDFont]])
      end

      it "registers a CMap before closing the current dictionary" do
        program = Eikogram::Postscript.parse(<<~PS)
          10 dict begin /Foo-H currentdict /CMap defineresource pop end
        PS
        expect(program.font_resources.map(&:to_a)).to eq([%w[Foo-H CMap]])
      end

      it "does not borrow a CIDFontName from a different dictionary" do
        program = Eikogram::Postscript.parse(<<~PS)
          /CIDFontName /Earlier def
          10 dict begin CIDFontName currentdict end /CIDFont defineresource pop
        PS
        expect(program.font_resources).to be_empty
      end

      { "cid.ps" => "InventoryCID", "cid_fdarray.ps" => "Ryumin-Light" }
        .each do |fixture, name|
        it "lists the CIDFont registration in #{fixture}" do
          source = read_fixture("fonts/#{fixture}")
          program = Eikogram::Postscript.parse(source)
          expect(program.font_resources.map(&:to_a)).to eq([[name, "CIDFont"]])
        end
      end

      it "keeps only literal descendants after a bound CMap" do
        program = Eikogram::Postscript.parse(
          "/cm /Map def /Earlier /Comp cm [/First (Second)] composefont",
        )
        expect(program.font_resources.map(&:to_a)).to eq(
          [%w[First CIDFont], %w[Second CIDFont]],
        )
      end

      it "keeps a literal CMap and descendants after a computed font name" do
        program = Eikogram::Postscript.parse(
          "/Earlier load (Map) [/Child] composefont",
        )
        expect(program.font_resources.map(&:to_a)).to eq(
          [%w[Map CMap], %w[Child CIDFont]],
        )
      end

      it "does not infer descendants from a mixed array" do
        program = Eikogram::Postscript.parse(
          "/C /M [/A /B pop /Child /CIDFont findresource] composefont",
        )
        expect(program.font_resources.map(&:to_a)).to eq([%w[Child CIDFont]])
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
          [ /Child /CIDFont findresource ]
          /Composite /Map [ /Direct ] composefont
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
      it "recognizes a procedure when its named dictionary is reopened" do
        program = Eikogram::Postscript.parse(
          "/D 10 dict def D begin /p {} def end D begin p end",
        )

        model = Eikogram::Postscript::Model
        procedure = program.body.grep(model::Literals::Procedure).first
        call = program.body[-2]
        expect(call).to be_a(model::InvokeProcedure)
        expect(call.procedure).to equal(procedure)
        expect(program.unknown_operators).not_to have_key("p")
      end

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
