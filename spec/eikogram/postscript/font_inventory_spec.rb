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

  describe "entry encodings" do
    def entry(source, name = "Custom")
      described_class.call(Eikogram::Postscript.parse(source))
        .find { |font| font.name == name }
    end

    def reencode(vector)
      <<~PS
        /Helvetica findfont dup length dict begin
        {1 index /FID ne {def} {pop pop} ifelse} forall
        /Encoding #{vector} def
        currentdict end /Custom exch definefont pop
      PS
    end

    it "reads built-in vectors in inline and begin/end font dictionaries" do
      source = <<~PS
        /One << /FontType 1 /Encoding StandardEncoding >> definefont pop
        10 dict begin /FontType 3 def /Encoding ISOLatin1Encoding def
        currentdict end /Two exch definefont pop
      PS
      expect(entry(source, "One").encoding)
        .to eq(Eikogram::Postscript::FontEncoding::STANDARD)
      expect(entry(source, "Two").encoding)
        .to eq(Eikogram::Postscript::FontEncoding::ISO_LATIN1)
    end

    it "pads a literal vector of glyph names" do
      font = entry("<< /FontName /Custom /FontType 3 /Encoding [/A /B] >>")
      expect(font.encoding.glyph_names([0, 1, 255])).to eq(%w[A B .notdef])
    end

    it "applies overrides to a named copy only on the re-encoded font" do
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

    it "accepts a previously bound base and inline literal overrides" do
      source = "/Vec ISOLatin1Encoding def #{reencode('Vec')}"
      expect(entry(source).encoding.glyph_names([233])).to eq(["eacute"])
      source = reencode("[/a /b] dup 1 /beta put")
      expect(entry(source).encoding.glyph_names([0, 1])).to eq(%w[a beta])
    end

    it "accepts a direct built-in or a previously bound literal vector" do
      expect(entry(reencode("StandardEncoding")).encoding)
        .to eq(Eikogram::Postscript::FontEncoding::STANDARD)
      source = "/Vec [#{'/a ' * 256}] def #{reencode('Vec')}"
      expect(entry(source).encoding.glyph_names([255])).to eq(["a"])
    end

    it "ignores definitions inside procedures and near misses of forall" do
      expect(entry("{ #{reencode('StandardEncoding')} }").encoding).to be_nil
      source = "{ /Custom << /Encoding [/a] >> definefont pop }"
      expect(entry(source).encoding).to be_nil
      source = reencode("StandardEncoding").sub("/FID", "/Other")
      expect(entry(source).encoding).to be_nil
    end

    it "leaves ambiguous bindings and unsupported vector operations unknown" do
      source = "/Vec [/a] def #{reencode('Vec')} /Vec [/b] def"
      expect(entry(source).encoding).to be_nil
      source = "/Vec [/a] def Vec 0 [/b] putinterval #{reencode('Vec')}"
      expect(entry(source).encoding).to be_nil
      ["[/a 2]", "[#{'/a ' * 257}]", "[/a] dup 0 [/b] putinterval",
       "StandardEncoding dup 65 /a put", "[/a] dup 256 /b put"].each do |form|
        expect(entry(reencode(form)).encoding).to be_nil
      end
    end

    it "rejects extra operations and repeated keys in inline dictionaries" do
      ["[/a] dup 0 [/b] putinterval", "[/a] /Encoding [/b]"].each do |form|
        source = "/Custom << /Encoding #{form} >> definefont pop"
        expect(entry(source).encoding).to be_nil
      end
    end

    it "discards the encoding after a get write or a second registration" do
      source = reencode("StandardEncoding")
      write = "/Custom findfont /Encoding get 65 /Alpha put"
      expect(entry(source + write).encoding).to be_nil
      expect(entry(source + reencode("[/b]")).encoding).to be_nil
    end

    it "discards an encoding written through a duplicate of the get result" do
      source = reencode("[/a]")
      ["0 /b put", "0 [/b] putinterval"].each do |write|
        change = "/Custom findfont /Encoding get dup #{write} pop"
        expect(entry(source + change).encoding).to be_nil
      end
    end

    it "treats a conditional write to a named vector as ambiguous" do
      source = <<~PS
        /Vec [/a] def
        true { Vec 0 /b put } if
        #{reencode('Vec')}
      PS
      expect(entry(source).encoding).to be_nil
    end

    it "keeps a vector when its name also occurs as unrelated literal data" do
      source = <<~PS
        /Vec pop
        /Vec [/a] def
        /Label /Vec def
        #{reencode('Vec')}
      PS
      expect(entry(source).encoding.glyph_names([0])).to eq(["a"])
    end

    it "still rejects a rebinding with an unsupported initializer" do
      source = "/Vec [/a] def #{reencode('Vec')} /Vec [/b] readonly def"
      expect(entry(source).encoding).to be_nil
    end

    it "discards a named vector rebound by store before or after use" do
      source = "/Vec [/a] def /Vec [/b] store #{reencode('Vec')}"
      expect(entry(source).encoding).to be_nil
      source = "/Vec [/a] def #{reencode('Vec')} /Vec StandardEncoding store"
      expect(entry(source).encoding).to be_nil
    end

    it "rejects conditional stores without accepting store as a definition" do
      source = "/Vec [/a] def true { /Vec [/b] store } if #{reencode('Vec')}"
      expect(entry(source).encoding).to be_nil
      expect(entry("/Vec [/a] store #{reencode('Vec')}").encoding).to be_nil
    end

    it "preserves a vector used as literal data in an unrelated store" do
      source = "/Vec [/a] def /Label /Vec store #{reencode('Vec')}"
      expect(entry(source).encoding.glyph_names([0])).to eq(["a"])
    end

    it "distinguishes a copied vector's binding from a same-named glyph" do
      source = "/Vec [/a] 256 array copy dup 0 /Vec put def #{reencode('Vec')}"
      expect(entry(source).encoding.glyph_names([0])).to eq(["Vec"])
    end

    [
      "/Custom findfont dup /Encoding get 0 /z put pop",
      "/Custom findfont /Encoding get /E exch def E 0 /z put",
      "/F /Custom findfont def F /Encoding get 0 /z put",
      "/Custom findfont /F exch def F /Encoding get 0 /x put",
      "/Custom findfont begin Encoding 0 /z put end",
    ].each do |write|
      it "discards the font encoding after #{write}" do
        expect(entry(reencode("[/a /b]") + write).encoding).to be_nil
      end
    end

    [
      "currentdict /Encoding [/x] put",
      "Encoding 0 /x put",
      "currentdict /Encoding get 0 /x put",
      "Encoding dup 0 [/x] putinterval pop",
    ].each do |write|
      it "discards the open font dictionary's encoding after #{write}" do
        source = <<~PS
          10 dict begin /FontType 3 def /Encoding [/a /b] def
            #{write}
          currentdict end /Custom exch definefont pop
        PS
        expect(entry(source).encoding).to be_nil
      end
    end

    it "keeps an open dictionary's vector across reads and unrelated writes" do
      source = <<~PS
        10 dict begin /FontType 3 def /Encoding [/a /b] def
          Encoding 0 get pop
          currentdict /Other [/x] put
          1 dict begin currentdict /Encoding [/y] put end
        currentdict end /Custom exch definefont pop
      PS
      expect(entry(source).encoding.glyph_names([0, 1])).to eq(%w[a b])
    end

    [
      "[/z /z] /Vec exch def",
      "/Vec load 0 /z put",
      "currentdict /Vec [/z /z] put",
      "userdict /Vec [/z /z] put",
      "[Vec] 0 get 0 /z put",
      "/Vec2 /Vec load def Vec2 0 /z put",
      "{ //Vec 0 /z put } exec",
    ].each do |write|
      it "discards a named vector changed by #{write}" do
        source = "/Vec [/a /b] def #{write} #{reencode('Vec')}"
        expect(entry(source).encoding).to be_nil
      end
    end

    it "discards a loaded vector mutated after font registration" do
      source = "/Vec [/a /b] def #{reencode('Vec')} /Vec load 0 /z put"
      expect(entry(source).encoding).to be_nil
    end

    it "discards a vector written through a bound inline dictionary" do
      source = <<~PS
        /D << /FontType 3 /Encoding [/a /b] >> def
        D /Encoding get 0 /z put
        /Custom D definefont pop
      PS
      expect(entry(source).encoding).to be_nil
    end

    it "keeps a font's vector when only a different font is changed" do
      source = <<~PS
        #{reencode('[/a /b]')}
        /Custom findfont dup /Encoding get 0 get pop pop
        /F /Other findfont def F /Encoding get 0 /z put
      PS
      expect(entry(source).encoding.glyph_names([0, 1])).to eq(%w[a b])
    end

    it "keeps the encoding of a bound dictionary accessed only for reading" do
      source = <<~PS
        /D << /FontType 3 /Encoding [/a /b] >> def
        D /Encoding get length pop
        /Custom D definefont pop
      PS
      expect(entry(source).encoding.glyph_names([0, 1])).to eq(%w[a b])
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
