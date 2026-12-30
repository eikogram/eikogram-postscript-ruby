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

  describe "statically known encodings" do
    def entry(source, name = "Custom")
      described_class.call(Eikogram::Postscript.parse(source))
        .find { |font| font.name == name }
    end

    def reencode(vector, name = "Custom")
      <<~PS
        /Helvetica findfont dup length dict begin
        {1 index /FID ne {def} {pop pop} ifelse} forall
        /Encoding #{vector} def currentdict end /#{name} exch definefont pop
      PS
    end

    it "recognises both built-in vectors in inline font dictionaries" do
      source = <<~PS
        /One << /FontType 1 /Encoding StandardEncoding >> definefont pop
        /Two << /FontType 3 /Encoding ISOLatin1Encoding >> definefont pop
      PS
      expect(entry(source, "One").encoding)
        .to eq(Eikogram::Postscript::FontEncoding::STANDARD)
      expect(entry(source, "Two").encoding)
        .to eq(Eikogram::Postscript::FontEncoding::ISO_LATIN1)
    end

    it "pads a literal array of glyph names" do
      font = entry("<< /FontName /Custom /FontType 3 /Encoding [/a /b] >>")
      expect(font.encoding.glyph_names([0, 1, 255])).to eq(%w[a b .notdef])
    end

    ["1 dict dup /Other 1 put pop",
     "1 dict begin /Other 1 def end"].each do |body|
      it "keeps the vector beside an unused helper containing #{body}" do
        source = <<~PS
          /Custom << /FontType 1 /Encoding StandardEncoding >> definefont pop
          /Helper { #{body} } def
        PS
        expect(entry(source).encoding)
          .to eq(Eikogram::Postscript::FontEncoding::STANDARD)
      end
    end

    it "retains the veto for a referenced procedure" do
      source = <<~PS
        /Custom << /FontType 1 /Encoding [/a] >> definefont pop
        /Change { /Custom findfont /Encoding get 0 /x put } def
        Change
      PS
      expect(entry(source).encoding).to be_nil
    end

    it "retains the veto for a procedure invoked through a computed name" do
      source = <<~PS
        /Custom << /FontType 3 /Encoding [/a] >> definefont pop
        /Change { /Custom findfont begin Encoding 0 /x put end } def
        (Change) cvn cvx exec
      PS
      expect(entry(source).encoding).to be_nil
    end

    it "rejects an indirect write even when the procedure takes the vector" do
      source = <<~PS
        #{reencode('[/a]')}
        /Change { 0 /x put } def
        /Custom findfont /Encoding get
        true currentdict (Change) cvn get if
      PS
      expect(entry(source).encoding).to be_nil
    end

    it "attaches the overridden vector only to the re-encoded font" do
      source = <<~PS
        /Vec StandardEncoding 256 array copy
        dup 65 /Alpha put dup 66 /Beta put def
        #{reencode('Vec')}
      PS
      font = entry(source)
      expect(font).to be_frozen
      expect(font.encoding.glyph_names("ABC")).to eq(%w[Alpha Beta C])
      expect(entry(source, "Helvetica").encoding).to be_nil
    end

    it "shares a single vector definition across classic re-encodings" do
      source = <<~PS
        /Vec StandardEncoding 256 array copy dup 65 /Alpha put def
        #{reencode('Vec', 'First')}
        #{reencode('Vec', 'Second')}
      PS
      %w[First Second].each do |name|
        glyphs = entry(source, name).encoding.glyph_names("AB")
        expect(glyphs).to eq(%w[Alpha B])
      end
    end

    it "rejects a shared vector used outside a matched re-encoding" do
      source = "/Vec [/a] def #{reencode('Vec')} { Vec 0 get }"
      expect(entry(source).encoding).to be_nil
    end

    it "keeps the font type but omits encoding for an unmatched exch" do
      source = <<~PS
        << /FontType 1 /Encoding StandardEncoding >>
        /Custom exch definefont pop
      PS
      font = entry(source)
      expect(font.font_type).to eq(1)
      expect(font.encoding).to be_nil
    end

    it "ignores encodings built in a procedure" do
      expect(entry("{ #{reencode('[/a]')} } exec").encoding).to be_nil
    end

    it "vetoes every encoding when a put follows a match" do
      source = <<~PS
        /Other << /Encoding StandardEncoding >> definefont pop
        #{reencode('[/a]')}
        /Custom findfont /Encoding get 0 /x put
      PS
      expect(entry(source).encoding).to be_nil
      expect(entry(source, "Other").encoding).to be_nil
    end

    it "vetoes a re-encoded font when a string can execute a write" do
      source = <<~PS
        #{reencode('[/a]')}
        (/Custom findfont /Encoding get 0 /x put) cvx exec
      PS
      expect(entry(source).encoding).to be_nil
    end

    it "vetoes an inline font when a string can execute a write" do
      source = <<~PS
        /Custom << /FontType 3 /Encoding [/a] >> definefont pop
        (/Custom findfont /Encoding get 0 /x put) cvx exec
      PS
      expect(entry(source).encoding).to be_nil
    end

    it "keeps the encoding when the same string is only data" do
      source = <<~PS
        #{reencode('[/a]')}
        (/Custom findfont /Encoding get 0 /x put) pop
      PS
      expect(entry(source).encoding.glyph_names([0])).to eq(["a"])
    end

    it "vetoes a load alias even inside a procedure in an array" do
      source = "#{reencode('[/a]')} [{ /Alias /StandardEncoding load def }]"
      expect(entry(source).encoding).to be_nil
    end

    it "rejects a redefined vector or font" do
      source = "/Vec [/a] def #{reencode('Vec')} /Vec [/b] def"
      expect(entry(source).encoding).to be_nil
      expect(entry(reencode("[/a]") + reencode("[/b]")).encoding).to be_nil
    end

    it "rejects a vector redefined with a string key before use" do
      source = "/Vec [/a] def (Vec) [/b] def #{reencode('Vec')}"
      expect(entry(source).encoding).to be_nil
    end

    it "rejects a vector redefined with a computed name" do
      source = "/Vec [/a] def (Vec) cvn [/b] def #{reencode('Vec')}"
      expect(entry(source).encoding).to be_nil
    end

    it "vetoes cvn even when no literal string contains the exact key" do
      source = "/Vec [/a] def (Vec!) 0 3 getinterval cvn [/b] def"
      expect(entry("#{source} #{reencode('Vec')}").encoding).to be_nil
    end

    it "rejects a vector redefined with a string key after use" do
      source = "/Vec [/a] def #{reencode('Vec')} (Vec) [/b] def"
      expect(entry(source).encoding).to be_nil
    end

    it "rejects a built-in encoding shadowed by a string key" do
      source = <<~PS
        (StandardEncoding) [/x] def
        /Custom << /FontType 1 /Encoding StandardEncoding >> definefont pop
      PS
      expect(entry(source).encoding).to be_nil
    end

    it "recognises a hex string key followed by an executable value" do
      source = "/Vec [/a] def <566563> StandardEncoding def #{reencode('Vec')}"
      expect(entry(source).encoding).to be_nil
    end

    it "does not treat a string value as a redefinition" do
      source = "/Vec [/a] def /Label (Vec) def #{reencode('Vec')}"
      expect(entry(source).encoding.glyph_names([0])).to eq(["a"])
    end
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

  %i[ruby native].each do |engine|
    context "with the #{engine} lexer" do
      let(:ps) { Eikogram::Postscript }
      let(:prologue) { "/FontSetInit /ProcSet findresource begin\n" }

      before do
        skip "parsanol native engine unavailable" if engine == :native &&
          !ps::Source::NativeEngine.available?
      end

      it "preserves binary CFF data and resumes font lookup" do
        payload = "\x01\x00\x04\x02(\x00\x01\x01".b
        source = "#{prologue}/Foo 8 StartData #{payload}\n" \
                 "/Foo findfont 12 scalefont setfont\n"
        program = ps.parse(source.b, engine: engine)
        expect(described_class.call(program).map(&:to_h))
          .to eq([font("Foo", :embedded, font_type: 2)])
        expect(program.body.last.keyword).to eq("setfont")
        output = ps.serialize(program)
        expect(output).to include("StartData\n#{payload}\n")
        reparsed = ps.parse(output, engine: engine)
        expect(reparsed.body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq([payload])
      end

      it "round-trips CFF bytes that would otherwise parse as separate words" do
        payload = "\x01\x00\x04\x02A\x00\xff\x01".b
        source = "#{prologue}/Foo 8 StartData\r\n#{payload}"
        program = ps.parse(source.b, engine: engine)
        output = ps.serialize(program)
        expect(output).to include("StartData\n#{payload}\n")
        reparsed = ps.parse(output, engine: engine)
        expect(reparsed.body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq([payload])
      end

      it "allows a DSC BeginData comment before the font name" do
        payload = "\x00%\xff(\n) \x00".b
        source = "#{prologue}%%BeginData: 26 Binary Bytes\n" \
                 "/Foo 8 StartData #{payload}\n%%EndData\n"
        program = ps.parse(source.b, engine: engine)
        expect(program.body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq([payload])
        expect(described_class.call(program).map(&:to_h))
          .to eq([font("Foo", :embedded, font_type: 2)])
      end

      it "rejects a short CFF payload at the start of the data" do
        expect { ps.parse("#{prologue}/Foo 8 StartData\nabc", engine: engine) }
          .to raise_error(ps::LexError, "truncated inline CFF data") { |error|
            expect(error.source_position).to eq([3, 1])
          }
      end

      it "keeps code after a locally defined StartData" do
        source = "/StartData { pop pop } def /Foo 8 StartData showpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(program.body.last.keyword).to eq("showpage")
      end

      it "leaves StartData without the FontSetInit prologue alone" do
        program = ps.parse("/Foo 800 StartData showpage", engine: engine)
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(program.body.last.keyword).to eq("showpage")
      end

      it "requires the prologue immediately before the font name" do
        source = "#{prologue}currentdict pop /Foo 8 StartData showpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(program.body.last.keyword).to eq("showpage")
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
