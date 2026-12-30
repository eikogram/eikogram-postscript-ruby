# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::FontInventory do
  def inventory(source)
    described_class.call(Eikogram::Postscript.parse(source)).map(&:to_h)
  end

  def font(name, classification, font_type: nil, cid_font_type: nil,
           kind: nil, cmap: nil, usecmap: nil, descendants: [])
    kind ||= cid_font_type.nil? ? :font : :cidfont
    { name: name, kind: kind, classification: classification,
      font_type: font_type, cid_font_type: cid_font_type, cmap: cmap,
      usecmap: usecmap, descendants: descendants }
  end

  def cmap(name, classification, usecmap: nil)
    font(name, classification, kind: :cmap, usecmap: usecmap)
  end

  def cidfont(name, classification)
    font(name, classification, kind: :cidfont)
  end

  it "classifies a file with only findfont Helvetica as standard-14" do
    expected = [font("Helvetica", :'standard-14')]
    expect(inventory(read_fixture("fonts/helvetica.ps"))).to eq(expected)
  end

  it "reports an embedded Type 1 resource even when also referenced" do
    expected = [font("InventoryTypeOne", :embedded, font_type: 1)]
    expect(inventory(read_fixture("fonts/type1.ps"))).to eq(expected)
  end

  it "reports a CID resource and its distinct CIDFontType declaration" do
    expected = [font("InventoryCID", :embedded, cid_font_type: 0)]
    expect(inventory(read_fixture("fonts/cid.ps"))).to eq(expected)
  end

  it "uses the program's ordered DSC body indices without header metadata" do
    program = Eikogram::Postscript.parse("/FontType 1 def /External findfont")
    comment = Eikogram::Postscript::Model::Program::DscComment
    program = Eikogram::Postscript::Model::Program.new(
      body: program.body,
      dsc_comments: [
        comment.new(text: "%%BeginResource: font Embedded", body_index: 0),
        comment.new(text: "%%EndResource", body_index: 3),
        comment.new(text: "%%DocumentNeededResources: font Needed",
                    body_index: program.body.size),
      ],
    )

    expected = [font("Embedded", :embedded, font_type: 1),
                font("External", :referenced), font("Needed", :referenced)]
    expect(described_class.call(program).map(&:to_h)).to eq(expected)
  end

  it "excludes FDArray dictionaries built with begin and end" do
    expected = [font("Ryumin-Light", :embedded, font_type: 9, cid_font_type: 0)]
    expect(inventory(read_fixture("fonts/cid_fdarray.ps"))).to eq(expected)
  end

  it "excludes inline FDArray dictionaries" do
    source = <<~PS
      %%BeginResource: CIDFont X
      << /CIDFontName /X /CIDFontType 0 /FontType 9
         /FDArray [ << /FontName /X-Sub /FontType 1 >> ]
      >> /CIDFont defineresource pop
      %%EndResource
    PS
    expected = [font("X", :embedded, font_type: 9, cid_font_type: 0)]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps FDArray references visible without borrowing internal types" do
    source = <<~PS
      << /CIDFontName /X /CIDFontType 0 /FontType 9
         /FDArray [ << /FontName /X-Sub /FontType 1
                      /setup { /X-Sub findfont } >> ] >>
      /FDArray [
        14 dict begin /FontName /Internal def /FontType 1 def
          /setup { /Selected 12 selectfont } def currentdict end
      ] def
    PS
    expected = [font("Selected", :referenced),
                font("X", :embedded, font_type: 9, cid_font_type: 0),
                font("X-Sub", :referenced)]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps an independent array structurally equal to an FDArray" do
    source = <<~PS
      /FDArray [ << /FontName /A /FontType 1 >> ] def
      [ << /FontName /A /FontType 1 >> ]
    PS
    expect(inventory(source)).to eq([font("A", :embedded, font_type: 1)])
  end

  it "keeps explicit registrations and dictionaries in other arrays embedded" do
    source = <<~PS
      /FDArray [ /Registered << /FontType 3 >> definefont pop ] def
      [ << /FontName /Independent /FontType 1 >> ]
    PS
    expected = [font("Independent", :embedded, font_type: 1),
                font("Registered", :embedded, font_type: 3)]
    expect(inventory(source)).to eq(expected)
  end

  it "collects selectfont, findfont and needed resource references once" do
    source = <<~PS
      %%DocumentNeededResources: font Needed Other
      %%+ font Continued
      %%+ procset NotAFont 1.0 0
      /Other findfont
      /Selected 12 selectfont
      /MatrixFont [1 0 0 1 0 0] selectfont
      /Other findfont
    PS
    expected = %w[Continued MatrixFont Needed Other Selected].map do |name|
      font(name, :referenced)
    end
    expect(inventory(source)).to eq(expected)
  end

  it "merges a parenthesized embedded resource with its needed font" do
    source = <<~PS
      %%DocumentNeededResources: font (Foo Bar)
      %%BeginResource: font (Foo Bar)
      10 dict begin /FontType 1 def currentdict end
      %%EndResource
    PS
    expect(inventory(source)).to eq([font("Foo Bar", :embedded, font_type: 1)])
  end

  it "decodes a parenthesized BeginFont name including escaped delimiters" do
    source = <<~'PS'
      %%BeginFont: (Foo Bar \(Bold\)) 1.0
      %%EndFont
    PS
    expect(inventory(source)).to eq([font("Foo Bar (Bold)", :embedded)])
  end

  it "reads a parenthesized needed font as one name" do
    expect(inventory(<<~PS)).to eq([font("Foo Bar", :referenced)])
      %%DocumentNeededResources: font (Foo Bar)
    PS
  end

  it "mixes bare and parenthesized names on needed resource lines" do
    source = <<~'PS'
      %%DocumentNeededResources: font Plain (Helvetica) (Foo  Bar) Other
      %%+ CIDFont (Family (Bold)) (Face\) One)
    PS
    expected = [
      cidfont("Face) One", :referenced),
      cidfont("Family (Bold)", :referenced),
      font("Foo  Bar", :referenced),
      font("Helvetica", :'standard-14'),
      font("Other", :referenced),
      font("Plain", :referenced),
    ]
    expect(inventory(source)).to eq(expected)
  end

  it "reads needed resources deferred to the trailer" do
    expect(inventory(<<~PS)).to eq([font("TrailerFont", :referenced)])
      %%DocumentNeededResources: (atend)
      %%Trailer
      %%DocumentNeededResources: font TrailerFont
    PS
  end

  it "ignores unrelated DSC continuations and resource kinds" do
    expect(inventory(<<~PS)).to eq([font("Actual", :embedded)])
      %%DocumentNeededResources: procset Utilities 1.0 0
      %%Title: Test
      %%+ font Unrelated
      %%BeginResource: procset Utilities
      %%BeginResource: font Actual
    PS
  end

  it "recognizes exactly the standard-14 font names" do
    names = %w[
      Courier Courier-Bold Courier-Oblique Courier-BoldOblique
      Helvetica Helvetica-Bold Helvetica-Oblique Helvetica-BoldOblique
      Times-Roman Times-Bold Times-Italic Times-BoldItalic Symbol ZapfDingbats
    ]
    source = names.map { |name| "/#{name} findfont" }.join("\n")
    source += "\n/HelveticaNeue findfont"
    expected = names.map { |name| font(name, :'standard-14') }
    expected << font("HelveticaNeue", :referenced)
    expect(inventory(source)).to match_array(expected)
  end

  it "uses resource boundaries to name anonymous font declarations" do
    source = <<~PS
      %%BeginResource: font First
      10 dict begin /FontType 1 def currentdict end
      %%EndResource
      /FontType 99 def
      %%BeginFont: Second
      /FontType 42 def
      %%EndFont
      /First findfont
    PS
    expected = [font("First", :embedded, font_type: 1),
                font("Second", :embedded, font_type: 42)]
    expect(inventory(source)).to eq(expected)
  end

  it "ends a needed resources continuation at an intervening statement" do
    expect(inventory(<<~PS)).to eq([font("Needed", :referenced)])
      %%DocumentNeededResources: font Needed
      showpage
      %%+ font Unrelated
    PS
  end

  it "resolves a named dictionary populated before definefont" do
    source = <<~PS
      /MyT3 10 dict def
      MyT3 begin
        /FontType 3 def
        /FontMatrix [1 0 0 1 0 0] def
        /BuildChar { pop pop } def
      end
      /MyT3 MyT3 definefont pop
    PS
    expect(inventory(source)).to eq([font("MyT3", :embedded, font_type: 3)])
  end

  it "registers the dictionary kept by dup across begin and end" do
    source = <<~PS
      /T3 10 dict dup begin
        /FontType 3 def /BuildChar { pop pop } def
      end definefont pop
    PS
    expect(inventory(source)).to eq([font("T3", :embedded, font_type: 3)])
  end

  it "registers a name-first dictionary returned by currentdict without dup" do
    source = <<~PS
      /MyT3 10 dict begin
        /FontType 3 def
      currentdict end definefont pop
    PS
    expect(inventory(source)).to eq([font("MyT3", :embedded, font_type: 3)])
  end

  ["length", "length 1 add"].each do |size|
    it "keeps a name-first font copied with forall and #{size} external" do
      source = <<~PS
        /Helvetica-ISO /Helvetica findfont dup #{size} dict begin
        { 1 index /FID ne {def} {pop pop} ifelse } forall
        /Encoding ISOLatin1Encoding def
        currentdict end definefont pop
      PS
      expected = [font("Helvetica", :'standard-14'),
                  font("Helvetica-ISO", :referenced)]
      expect(inventory(source)).to eq(expected)
    end

    it "keeps a name-first font re-encoded with copy and #{size} external" do
      source = <<~PS
        /Times-ISO /Times-Roman findfont dup #{size} dict copy begin
        /Encoding ISOLatin1Encoding def
        currentdict end definefont pop
      PS
      expected = [font("Times-ISO", :referenced),
                  font("Times-Roman", :'standard-14')]
      expect(inventory(source)).to eq(expected)
    end
  end

  it "uses the registered name of a bound inline dictionary" do
    source = <<~PS
      /F << /FontType 3 /BuildChar { pop pop } >> def
      /MyF F definefont pop
    PS
    expect(inventory(source)).to eq([font("MyF", :embedded, font_type: 3)])
  end

  it "keeps a re-encoded standard font and its derivative external" do
    source = <<~PS
      /Helvetica findfont dup length dict begin
      { 1 index /FID ne {def} {pop pop} ifelse } forall
      /Encoding ISOLatin1Encoding def
      currentdict end
      /Helvetica-ISO exch definefont pop
    PS
    expected = [font("Helvetica", :'standard-14'),
                font("Helvetica-ISO", :referenced)]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps a font copied with forall into a larger dictionary external" do
    source = <<~PS
      /Helvetica findfont dup length 1 add dict begin
      { 1 index /FID ne {def} {pop pop} ifelse } forall
      /Encoding ISOLatin1Encoding def
      currentdict end /Helvetica-ISO exch definefont pop
    PS
    expected = [font("Helvetica", :'standard-14'),
                font("Helvetica-ISO", :referenced)]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps a font re-encoded with Level 2 dictionary copy external" do
    source = <<~PS
      /Helvetica findfont dup length dict copy begin
      /Encoding ISOLatin1Encoding def
      currentdict end /Helvetica-ISO exch definefont pop
    PS
    expected = [font("Helvetica", :'standard-14'),
                font("Helvetica-ISO", :referenced)]
    expect(inventory(source)).to eq(expected)
  end

  it "lists needed CIDFont resources including continuations" do
    source = <<~PS
      %%DocumentNeededResources: CIDFont Ryumin-Light
      %%+ CIDFont KozMin
    PS
    expected = [cidfont("KozMin", :referenced),
                cidfont("Ryumin-Light", :referenced)]
    expect(inventory(source)).to eq(expected)
  end

  it "lists a Type 0 composefont with its CMap and CIDFont descendant" do
    expected = [
      cidfont("InventoryCID", :referenced),
      cmap("InventoryCMap-H", :embedded, usecmap: "InventoryParent-H"),
      cmap("InventoryParent-H", :referenced),
      font("InventoryType0", :embedded, font_type: 0,
                                        cmap: "InventoryCMap-H",
                                        descendants: ["InventoryCID"]),
    ]
    expect(inventory(read_fixture("fonts/type0_cmap.ps"))).to eq(expected)
  end

  it "records needed CMap resources and findresource references" do
    source = <<~PS
      %%DocumentNeededResources: CMap Needed-H
      /UniJIS-UCS2-H /CMap findresource pop
      /Face /CIDFont findresource pop
      /Plain /Font findresource pop
      /Other /ProcSet findresource pop
    PS
    expected = [cidfont("Face", :referenced), cmap("Needed-H", :referenced),
                font("Plain", :referenced),
                cmap("UniJIS-UCS2-H", :referenced)]
    expect(inventory(source)).to eq(expected)
  end

  it "classifies a FontSetInit StartData CFF embedding as font type 2" do
    expected = [font("InventoryCFF", :embedded, font_type: 2)]
    expect(inventory(read_fixture("fonts/cff.ps"))).to eq(expected)
  end

  definitions = ["def", "bind def"]
  indirect_definitions = {
    "put" => "userdict /StartData { pop pop } put",
    "load def" => "/foo { pop pop } def /StartData /foo load def",
    "store" => "/StartData { pop pop } store",
    "bind store" => "/StartData { pop pop } bind store",
  }
  setup_forms = {
    "a called procedure" => "/setup { /StartData { pop pop } def } def setup",
    "a dictionary copy" =>
      "/D << /StartData { pop pop } >> def D 2 dict copy begin",
    "a nested dictionary" =>
      "/P << /D << /StartData { pop pop } >> >> def P /D get begin",
  }
  counts = [800, 8]
  dictionaries = {
    "a named dictionary" =>
      "/D 1 dict def D begin /StartData { pop pop } bind def end",
    "a dictionary retained by dup" =>
      "/D 1 dict dup begin /StartData { pop pop } def end def",
    "a dictionary saved by currentdict" =>
      "/D 1 dict begin /StartData { pop pop } def currentdict end def",
    "a dictionary literal" => "/D << /StartData { pop pop } >> def",
    "a dictionary populated by put" =>
      "/D 1 dict def D /StartData { pop pop } put",
  }
  %i[ruby native].each do |engine|
    context "with the #{engine} lexer" do
      let(:ps) { Eikogram::Postscript }
      let(:payload) { "\x01\x00\x04\x02(\x00\x01\x01".b }

      before do
        skip "parsanol native engine unavailable" if engine == :native &&
          !ps::Source::NativeEngine.available?
      end

      it "preserves binary CFF data and resumes font lookup" do
        source = "/FontSetInit /ProcSet findresource begin\n" \
                 "/Foo 8 StartData #{payload}\n" \
                 "/Foo findfont 12 scalefont setfont\n"
        program = ps.parse(source.b, engine: engine)
        expect(described_class.call(program).map(&:to_h))
          .to eq([font("Foo", :embedded, font_type: 2)])
        expect(program.body.last.keyword).to eq("setfont")
        expect(ps.serialize(program)).to include("StartData\n#{payload}\n")
      end

      it "round-trips CFF bytes that would otherwise parse as separate words" do
        payload = "\x01\x00\x04\x02A\x00\xff\x01".b
        program = ps.parse("/Foo 8 StartData\r\n#{payload}".b, engine: engine)
        output = ps.serialize(program)
        expect(output).to include("StartData\n#{payload}\n")
        reparsed = ps.parse(output, engine: engine)
        expect(reparsed.body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq([payload])
      end

      it "rejects a short CFF payload at the start of the data" do
        expect { ps.parse("/Foo 8 StartData\nabc", engine: engine) }
          .to raise_error(ps::LexError, "truncated inline CFF data") { |error|
            expect(error.source_position).to eq([2, 1])
          }
      end

      definitions.each do |definition|
        it "keeps code after a local StartData procedure (#{definition})" do
          source = "/StartData { pop pop } #{definition}\n" \
                   "/Foo 8 StartData showpage\n"
          program = ps.parse(source, engine: engine)
          expect(program.body[-2]).to be_a(ps::Model::InvokeProcedure)
          expect(program.body.last.keyword).to eq("showpage")
          expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
          expect(described_class.call(program)).to be_empty
          expect(ps.serialize(program)).to include("StartData\nshowpage\n")
        end
      end

      indirect_definitions.each do |form, setup|
        counts.each do |count|
          it "keeps code after #{count} StartData defined with #{form}" do
            source = "#{setup}\n/Foo #{count} StartData showpage\nnewpath\n"
            program = ps.parse(source, engine: engine)
            body = program.body
            expect(body.grep(ps::Model::Program::InlineData)).to be_empty
            expect(body.last(3).map(&:keyword))
              .to eq(%w[StartData showpage newpath])
            expect(body[-3].procedure)
              .to equal(body.grep(ps::Model::Literals::Procedure).first)
            expect(described_class.call(program)).to be_empty
            output = ps.serialize(program)
            expect(output).to include("StartData\nshowpage\nnewpath\n")
            expect(output.lines.count("showpage\n")).to eq(1)
          end
        end
      end

      setup_forms.each do |form, setup|
        it "resolves StartData through #{form}" do
          source = "#{setup}\n/Foo 800 StartData showpage\nnewpath\n"
          program = ps.parse(source, engine: engine)
          expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
          expect(program.body[-3]).to be_a(ps::Model::InvokeProcedure)
          expect(program.body.last(3).map(&:keyword))
            .to eq(%w[StartData showpage newpath])
          expect(described_class.call(program)).to be_empty
        end
      end

      it "stores a replacement in the dictionary that already owns StartData" do
        source = "/StartData {} def 1 dict begin\n" \
                 "/StartData { pop pop } store end\n" \
                 "/Foo 8 StartData showpage"
        program = ps.parse(source, engine: engine)
        procedures = program.body.grep(ps::Model::Literals::Procedure)
        expect(program.body[-2].procedure).to equal(procedures.last)
      end

      it "keeps code after a non-procedure StartData definition" do
        source = "/StartData 0 def /Foo 8 StartData pop pop pop showpage"
        program = ps.parse(source, engine: engine)
        output = ps.serialize(program)
        [program, ps.parse(output, engine: engine)].each do |result|
          expect(result.body.grep(ps::Model::Program::InlineData)).to be_empty
          expect(result.body.last(5).map(&:keyword))
            .to eq(%w[StartData pop pop pop showpage])
          expect(described_class.call(result)).to be_empty
        end
        expect(output).to include("StartData\npop\npop\npop\nshowpage\n")
      end

      it "ignores a StartData definition inside an uncalled procedure" do
        source = "/setup { /StartData {} def } def\n/Foo 3 StartData (ab"
        program = ps.parse(source, engine: engine)
        expect(program.body.last.bytes).to eq("(ab")
      end

      dictionaries.each do |form, setup|
        it "keeps StartData when reopening #{form}" do
          source = "#{setup}\nD begin /Local 8 StartData showpage end\n" \
                   "/Foo 8 StartData #{payload}\n"
          program = ps.parse(source.b, engine: engine)
          expect(program.body.grep(ps::Model::InvokeProcedure).map(&:name))
            .to eq(["StartData"])
          expect(program.body.grep(ps::Model::Program::InlineData).map(&:bytes))
            .to eq([payload])
          expect(described_class.call(program).map(&:to_h))
            .to eq([font("Foo", :embedded, font_type: 2)])
          expect(ps.serialize(program)).to include("StartData\nshowpage\nend\n")
        end
      end

      it "uses the innermost StartData binding for each call" do
        source = "/D 1 dict def D begin /StartData { pop pop } def end\n" \
                 "/StartData { exch pop pop } def\n" \
                 "D begin /Local 8 StartData showpage end\n" \
                 "/FontSetInit /ProcSet findresource begin\n" \
                 "/Foo 8 StartData #{payload}\nend\n" \
                 "/Outer 8 StartData showpage\n"
        program = ps.parse(source.b, engine: engine)
        calls = program.body.grep(ps::Model::InvokeProcedure)
        expect(calls.map(&:procedure))
          .to eq(program.body.grep(ps::Model::Literals::Procedure))
        expect(program.body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq([payload])
        expect(described_class.call(program).map(&:to_h))
          .to eq([font("Foo", :embedded, font_type: 2)])
      end

      it "restores the CFF reader when the defining dictionary ends" do
        source = "1 dict begin /StartData { pop pop } bind def\n" \
                 "1 dict begin end /Local 8 StartData showpage end\n" \
                 "/FontSetInit /ProcSet findresource begin\n" \
                 "/Foo 8 StartData #{payload}\nend"
        program = ps.parse(source.b, engine: engine)
        expect(program.body.grep(ps::Model::InvokeProcedure).map(&:name))
          .to eq(["StartData"])
        expect(program.body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq([payload])
        expect(described_class.call(program).map(&:to_h))
          .to eq([font("Foo", :embedded, font_type: 2)])
        expect(ps.serialize(program)).to include("StartData\n#{payload}\n")
      end
    end
  end

  it "recognizes a font registered by exchanging a dictionary and name" do
    source = <<~PS
      10 dict begin /FontType 42 def currentdict end
      /Registered exch definefont
    PS
    expected = [font("Registered", :embedded, font_type: 42)]
    expect(inventory(source)).to eq(expected)
  end

  it "retains the inline font type and descendant across exch definefont" do
    source = <<~PS
      << /FontType 0 /FMapType 2 /FDepVector [/KozMin findfont]
         /Encoding [0] >> /T0 exch definefont pop
    PS
    expected = [font("KozMin", :referenced),
                font("T0", :embedded, font_type: 0)]
    expect(inventory(source)).to eq(expected)
  end

  it "gives embedding precedence over a standard-14 name" do
    source = <<~PS
      /Helvetica findfont
      /Helvetica << /FontName /Helvetica /FontType 42 /sfnts [] >> definefont
    PS
    expected = [font("Helvetica", :embedded, font_type: 42)]
    expect(inventory(source)).to eq(expected)
  end

  it "discovers inline dictionaries and definefont names without DSC" do
    source = <<~PS
      << /FontName /Declared /FontType 1 >>
      /Registered << /FontType 42 >> definefont
      /Untyped << >> definefont
    PS
    expected = [
      font("Declared", :embedded, font_type: 1),
      font("Registered", :embedded, font_type: 42),
      font("Untyped", :embedded),
    ]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps types associated with their own dictionary names" do
    source = <<~PS
      10 dict begin /FontName /First def
        /FontType 1 def
        /Private 2 dict begin /FontType 99 def currentdict end def
      currentdict end
      10 dict begin /FontType 42 def /FontName /Second def currentdict end
      << /CIDFontType 2 /CIDFontName /CID >>
    PS
    expected = [
      font("CID", :embedded, cid_font_type: 2),
      font("First", :embedded, font_type: 1),
      font("Second", :embedded, font_type: 42),
    ]
    expect(inventory(source)).to eq(expected)
  end

  it "walks nested procedures, arrays and dictionary values" do
    source = <<~PS
      /setup { /ProcFont findfont } def
      setup
      [ { /ArrayFont 10 selectfont } ]
      << /setup { /DictFont findfont } >>
    PS
    expected = %w[ArrayFont DictFont ProcFont].map do |name|
      font(name, :referenced)
    end
    expect(inventory(source)).to eq(expected)
  end

  it "ignores unrelated literals, comments and computed names" do
    expect(inventory(<<~PS)).to eq([])
      % /CommentFont findfont
      (/StringFont findfont) pop
      /NotAFont pop
      << /FontName /JustMetadata >>
      /Unknown load findfont
    PS
  end

  it "returns immutable results without changing the parsed program" do
    program = Eikogram::Postscript.parse("/Helvetica findfont")
    before = Eikogram::Postscript.serialize(program)
    result = described_class.call(program)

    expect(result).to be_frozen
    expect(result.first).to be_frozen
    expect(result.first.name).to be_frozen
    expect(Eikogram::Postscript.serialize(program)).to eq(before)
    expect(described_class.call(program)).to eq(result)
  end
end
