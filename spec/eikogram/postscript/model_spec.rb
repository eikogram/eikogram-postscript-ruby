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

      it "lists the exchanged CIDFont registration in the CID fixture" do
        program = Eikogram::Postscript.parse(read_fixture("fonts/cid.ps"))

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "InventoryCID", category: "CIDFont" }],
        )
      end

      it "keeps the parsed findfont name after a stack copy" do
        program = Eikogram::Postscript.parse(
          "/A /B 1 copy pop pop findfont pop",
        )

        expect(program.body[-2].name.value).to eq("A")
        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "A", category: "Font" }],
        )
      end

      it "keeps the parsed selectfont name and size after a stack copy" do
        program = Eikogram::Postscript.parse(
          "/A 12 /B 1 copy pop pop selectfont",
        )

        expect(program.body.last.operand_values.map(&:value)).to eq(["A", 12])
        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "A", category: "Font" }],
        )
      end

      it "keeps the literal font name when the size is bound" do
        program = Eikogram::Postscript.parse(
          "/size 12 def /Helvetica size selectfont",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" }],
        )
      end

      it "preserves the earlier font while multiplying a bound size" do
        program = Eikogram::Postscript.parse(<<~PS)
          /size 12 def /Earlier /Helvetica size 2 mul selectfont findfont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "preserves both font names when dup squares a bound size" do
        program = Eikogram::Postscript.parse(<<~PS)
          /size 4 def /Earlier /Helvetica size dup mul selectfont findfont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "uses both copies of a literal font name with a literal scale" do
        program = Eikogram::Postscript.parse(
          "/Face dup 12 selectfont /CIDFont findresource pop",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Face", category: "Font" },
           { name: "Face", category: "CIDFont" }],
        )
      end

      it "retains a duplicated literal below a bound scale" do
        program = Eikogram::Postscript.parse(<<~PS)
          /size 4 def
          /Face dup size selectfont /CIDFont findresource pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Face", category: "Font" },
           { name: "Face", category: "CIDFont" }],
        )
      end

      it "keeps a computed scale in one slot across chained arithmetic" do
        program = Eikogram::Postscript.parse(<<~PS)
          /size -12 def
          /Earlier (A Font) size abs 2 div 1 add selectfont findfont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "A Font", category: "Font" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "recovers a bound scale without changing the parsed operator" do
        program = Eikogram::Postscript.parse(
          "/scale 12 def /Helvetica scale selectfont",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" }],
        )
        transforms = Eikogram::Postscript::Model::Operators::Transformations
        expect(program.body[-2]).to be_a(transforms::Scale)
        expect(program.unknown_operators).to be_empty
      end

      it "preserves the operand below a font selected with a bound matrix" do
        program = Eikogram::Postscript.parse(<<~PS)
          /m [12 0 0 12 0 0] def
          /Earlier (A Font) m selectfont findfont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "A Font", category: "Font" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "keeps the CIDFont registration name with a bound dictionary" do
        program = Eikogram::Postscript.parse(
          "/D << >> def /Face D /CIDFont defineresource pop",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Face", category: "CIDFont" }],
        )
      end

      it "preserves the operand below a bound resource registration" do
        program = Eikogram::Postscript.parse(<<~PS)
          /D 10 dict def
          /Earlier /Map D /CMap defineresource pop findfont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Map", category: "CMap" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "does not borrow an earlier literal when the names are also bound" do
        program = Eikogram::Postscript.parse(<<~PS)
          /face /Helvetica def /size 12 def /D << >> def
          /First /Second face size selectfont
          /Third /Fourth face D /Font defineresource pop
        PS

        expect(program.font_resources).to be_empty
      end

      it "keeps outer value bindings inside a serialized procedure" do
        program = Eikogram::Postscript.parse(<<~PS)
          /scale 12 def /D << >> def
          /setup {
            /Helvetica scale selectfont
            /Face D /Font defineresource pop
          } def
        PS
        source = Eikogram::Postscript.serialize(program)

        expect(Eikogram::Postscript.parse(source).font_resources.map(&:to_h))
          .to eq([{ name: "Helvetica", category: "Font" },
                  { name: "Face", category: "Font" }])
      end

      it "restores a shadowed font operator after leaving a dictionary" do
        program = Eikogram::Postscript.parse(<<~PS)
          1 dict begin /selectfont 12 def
            /Courier selectfont pop pop
          end
          /Helvetica 12 selectfont
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Helvetica", category: "Font" }],
        )
      end

      it "keeps exchanged resource names in their declared categories" do
        program = Eikogram::Postscript.parse(<<~PS)
          10 dict begin /CIDFontType 0 def currentdict end
          /MyCID exch /CIDFont defineresource pop
          << /CMapType 1 >> /MyMap exch /CMap defineresource pop
          << /FontType 3 >> /MyFont exch /Font defineresource pop
          << >> /Other exch /Pattern defineresource pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "MyCID", category: "CIDFont" },
           { name: "MyMap", category: "CMap" },
           { name: "MyFont", category: "Font" }],
        )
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

      it "preserves the operand below a bound definefont dictionary" do
        program = Eikogram::Postscript.parse(<<~PS)
          /F << /FontType 3 >> def
          /Earlier /Registered F definefont pop findfont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Registered", category: "Font" },
           { name: "Earlier", category: "Font" }],
        )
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

      it "keeps the parsed composite name after array astore" do
        program = Eikogram::Postscript.parse(<<~PS)
          /C /Identity-H /CMap findresource
          /X /CIDFont findresource 1 array astore composefont pop
        PS

        expect(program.body[-2].name.value).to eq("C")
        expect(program.font_resources.map(&:to_a)).to eq(
          [["Identity-H", "CMap"], ["X", "CIDFont"], ["C", "Font"]],
        )
      end

      it "keeps a literal CMap and composite name with multiple stored CIDs" do
        program = Eikogram::Postscript.parse(<<~PS)
          /C /Map /X /CIDFont findresource /Y /CIDFont findresource
          2 array astore composefont pop
        PS

        expect(program.font_resources.map(&:to_a)).to eq(
          [["X", "CIDFont"], ["Y", "CIDFont"], ["C", "Font"], ["Map", "CMap"]],
        )
      end

      it "uses the parsed composite operands when the stack is unknown" do
        program = Eikogram::Postscript.parse(<<~PS)
          /C /Map /X /CIDFont findresource flush 1 array astore composefont pop
        PS

        expect(program.font_resources.map(&:to_a)).to eq(
          [["X", "CIDFont"], ["C", "Font"], ["Map", "CMap"]],
        )
      end

      it "keeps the font and CMap categories with a bound descendant array" do
        program = Eikogram::Postscript.parse(
          "/kids [/A] def /Comp /Identity-H kids composefont pop",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Comp", category: "Font" },
           { name: "Identity-H", category: "CMap" }],
        )
      end

      it "preserves the operand below a composite with bound descendants" do
        program = Eikogram::Postscript.parse(<<~PS)
          /kids [/A] def
          /Earlier /Comp /Identity-H kids composefont pop findfont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Comp", category: "Font" },
           { name: "Identity-H", category: "CMap" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "preserves the earlier font when installing a recovered composite" do
        program = Eikogram::Postscript.parse(<<~PS)
          /kids [/A] def
          /Earlier /Comp /Map kids composefont setfont findfont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Comp", category: "Font" },
           { name: "Map", category: "CMap" },
           { name: "Earlier", category: "Font" }],
        )
      end

      it "keeps a CMap lookup in its slot before a bound descendant array" do
        program = Eikogram::Postscript.parse(<<~PS)
          /kids [/A] def
          /Comp /Identity-H /CMap findresource kids composefont pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Identity-H", category: "CMap" },
           { name: "Comp", category: "Font" }],
        )
      end

      it "lists the font and CIDFont without guessing a bound CMap" do
        program = Eikogram::Postscript.parse(
          "/cm /Identity-H def /Comp cm [/A] composefont pop",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Comp", category: "Font" },
           { name: "A", category: "CIDFont" }],
        )
      end

      it "ignores earlier names when both composite operands are bound" do
        program = Eikogram::Postscript.parse(<<~PS)
          /cm /Identity-H def /kids [/A] def
          /Earlier /Comp cm kids composefont pop pop
        PS

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Comp", category: "Font" }],
        )
      end

      it "distinguishes a bound CMap from an unresolved descendant array" do
        program = Eikogram::Postscript.parse(
          "/cm /Identity-H def /Earlier /Comp cm externalKids composefont pop",
        )

        expect(program.font_resources.map(&:to_h)).to eq(
          [{ name: "Comp", category: "Font" }],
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
