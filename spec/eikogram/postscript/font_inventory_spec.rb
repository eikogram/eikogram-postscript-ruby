# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::FontInventory do
  let(:latin1) { Eikogram::Postscript::FontEncoding::ISO_LATIN1 }
  let(:standard) { Eikogram::Postscript::FontEncoding::STANDARD }

  def inventory(source)
    described_class.call(Eikogram::Postscript.parse(source)).map(&:to_h)
  end

  def font(name, classification, font_type: nil, cid_font_type: nil,
           kind: nil, cmap: nil, usecmap: nil, descendants: [], encoding: nil)
    kind ||= cid_font_type.nil? ? :font : :cidfont
    { name: name, kind: kind, classification: classification,
      font_type: font_type, cid_font_type: cid_font_type, cmap: cmap,
      usecmap: usecmap, descendants: descendants, encoding: encoding }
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
                  font("Helvetica-ISO", :referenced, encoding: latin1)]
      expect(inventory(source)).to eq(expected)
    end

    it "keeps a name-first font re-encoded with copy and #{size} external" do
      source = <<~PS
        /Times-ISO /Times-Roman findfont dup #{size} dict copy begin
        /Encoding ISOLatin1Encoding def
        currentdict end definefont pop
      PS
      expected = [font("Times-ISO", :referenced, encoding: latin1),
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
                font("Helvetica-ISO", :referenced, encoding: latin1)]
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
                font("Helvetica-ISO", :referenced, encoding: latin1)]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps a font re-encoded with Level 2 dictionary copy external" do
    source = <<~PS
      /Helvetica findfont dup length dict copy begin
      /Encoding ISOLatin1Encoding def
      currentdict end /Helvetica-ISO exch definefont pop
    PS
    expected = [font("Helvetica", :'standard-14'),
                font("Helvetica-ISO", :referenced, encoding: latin1)]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps literal overrides on the re-encoded font alone" do
    source = <<~PS
      /Helvetica findfont dup length dict begin
      { 1 index /FID ne {def} {pop pop} ifelse } forall
      /Encoding StandardEncoding 256 array copy
        dup 65 /Alpha put dup 233 /eacute put readonly def
      currentdict end /Custom exch definefont pop
      /Custom findfont
    PS
    custom = standard.with_overrides(65 => "Alpha", 233 => "eacute")
    expected = [font("Custom", :referenced, encoding: custom),
                font("Helvetica", :'standard-14')]
    expect(inventory(source)).to eq(expected)
  end

  it "reads built-in and custom vectors in inline dictionaries" do
    source = <<~PS
      /A << /FontType 1 /Encoding StandardEncoding >> definefont pop
      << /FontName /B /FontType 3 /Encoding [/.notdef /star] >>
    PS
    custom = Eikogram::Postscript::FontEncoding.new(%w[.notdef star])
    expected = [font("A", :embedded, font_type: 1, encoding: standard),
                font("B", :embedded, font_type: 3, encoding: custom)]
    expect(inventory(source)).to eq(expected)
  end

  it "resolves a named literal array without changing the parsed program" do
    source = <<~PS
      /MyEncoding [/.notdef /star] readonly def
      /Stars << /FontType 3 /Encoding MyEncoding >> definefont pop
    PS
    program = Eikogram::Postscript.parse(source)
    before = Eikogram::Postscript.serialize(program)
    entry = described_class.call(program).first
    expect(entry.encoding.glyph_names([1, 0])).to eq(%w[star .notdef])
    expect(entry.encoding).to be_frozen
    expect(Eikogram::Postscript.serialize(program)).to eq(before)
  end

  it "leaves a dictionary's partially parsed encoding expression unresolved" do
    source = <<~PS
      /A << /FontType 1 /Encoding StandardEncoding 256 array copy
            dup 65 /Alpha put >> definefont pop
      /B << /FontType 1 /Encoding StandardEncoding >> definefont pop
    PS
    expected = [font("A", :embedded, font_type: 1),
                font("B", :embedded, font_type: 1, encoding: standard)]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps a resource's encoding even when the font type is unknown" do
    source = <<~PS
      %%BeginResource: font First
      /Encoding StandardEncoding def
      %%EndResource
      %%BeginResource: font Second
      /Encoding unknownVector def
      %%EndResource
    PS
    expected = [font("First", :embedded, encoding: standard),
                font("Second", :embedded)]
    expect(inventory(source)).to eq(expected)
  end

  it "copies the source vector's length and leaves the source intact" do
    source = <<~PS
      /Local StandardEncoding dup length array copy def
      Local 65 /Alpha put
      /A << /Encoding Local >> definefont pop
      /B << /Encoding StandardEncoding >> definefont pop
    PS
    custom = standard.with_overrides(65 => "Alpha")
    expected = [font("A", :embedded, encoding: custom),
                font("B", :embedded, encoding: standard)]
    expect(inventory(source)).to eq(expected)
  end

  it "uses a named vector and applies literal puts to a private copy" do
    source = <<~PS
      /BaseEncoding ISOLatin1Encoding def
      /A 10 dict dup begin
        /FontType 3 def /Encoding BaseEncoding 256 array copy def
        Encoding 65 /Alpha put
      end definefont pop
      /B 10 dict dup begin /Encoding BaseEncoding def end definefont pop
    PS
    custom = latin1.with_overrides(65 => "Alpha")
    expected = [font("A", :embedded, font_type: 3, encoding: custom),
                font("B", :embedded, encoding: latin1)]
    expect(inventory(source)).to eq(expected)
  end

  it "recognizes a Type 1 array initialized with .notdef and dup put" do
    source = <<~PS
      %%BeginResource: font Custom
      /FontType 1 def
      /Encoding 256 array
      0 1 255 {1 index exch /.notdef put} for
      dup 65 /A put dup 65 /Alpha put readonly def
      %%EndResource
    PS
    encoding = inventory(source).first.fetch(:encoding)
    expect(encoding.glyph_names("ABC")).to eq(%w[Alpha .notdef .notdef])
  end

  it "shares puts through aliases but keeps copied arrays independent" do
    source = <<~PS
      /Local StandardEncoding 256 array copy def
      /Alias Local def
      /Separate Alias 256 array copy def
      Local 65 /Alpha put
      Alias 66 /Beta put
      /A << /Encoding Alias >> definefont pop
      /B << /Encoding Local >> definefont pop
      /C << /Encoding Separate >> definefont pop
    PS
    encodings = inventory(source).map { |entry| entry[:encoding] }
    expect(encodings.map { |encoding| encoding.glyph_names("AB") })
      .to eq([%w[Alpha Beta], %w[Alpha Beta], %w[A B]])
  end

  it "keeps a font dictionary's array when its original name is rebound" do
    source = <<~PS
      /Local StandardEncoding 256 array copy def
      /F << /Encoding Local >> def
      /Alias Local def
      /Local ISOLatin1Encoding def
      Alias 65 /Alpha put
      /A F definefont pop
      /B << /Encoding Local >> definefont pop
    PS
    custom = standard.with_overrides(65 => "Alpha")
    expect(inventory(source)).to eq([font("A", :embedded, encoding: custom),
                                     font("B", :embedded, encoding: latin1)])
  end

  it "updates a registered font when an alias is written later" do
    source = <<~PS
      /Local StandardEncoding 256 array copy def
      /A << /Encoding Local >> definefont pop
      /Alias Local def
      Alias 65 /Alpha put
    PS
    encoding = inventory(source).first.fetch(:encoding)
    expect(encoding.glyph_names("A")).to eq(["Alpha"])
    expect(encoding).to be_frozen
  end

  it "applies putinterval to the bound array and its aliases" do
    source = <<~PS
      /MyE StandardEncoding 256 array copy def
      /Alias MyE def
      MyE 65 [/Alpha /Beta] putinterval
      /A << /FontType 1 /Encoding MyE >> definefont pop
      /B << /Encoding Alias >> definefont pop
    PS
    custom = standard.with_overrides(65 => "Alpha", 66 => "Beta")
    expected = [font("A", :embedded, font_type: 1, encoding: custom),
                font("B", :embedded, encoding: custom)]
    expect(inventory(source)).to eq(expected)
  end

  ["65 [/Alpha makeGlyph]", "255 [/Alpha /Beta]", "64 1 add [/Alpha]"]
    .each do |args|
    it "invalidates a vector after unresolved #{args} putinterval" do
      source = <<~PS
        /MyE StandardEncoding 256 array copy def
        MyE #{args} putinterval
        /A << /Encoding MyE >> definefont pop
      PS
      expect(inventory(source)).to eq([font("A", :embedded)])
    end
  end

  ["/fix { MyE 65 /Alpha put } def fix", "{ MyE 65 /Alpha put } exec"]
    .each do |call|
    it "invalidates a named array written by #{call}" do
      source = <<~PS
        /MyE StandardEncoding 256 array copy def
        /Other MyE 256 array copy def
        /unused { Other 65 /Gamma put } def
        #{call}
        /A << /FontType 1 /Encoding MyE >> definefont pop
        /B << /Encoding Other >> definefont pop
      PS
      expected = [font("A", :embedded, font_type: 1),
                  font("B", :embedded, encoding: standard)]
      expect(inventory(source)).to eq(expected)
    end
  end

  it "tracks writes through a registered font's Encoding array" do
    source = <<~PS
      /MyE StandardEncoding 256 array copy def
      /A << /FontType 1 /Encoding MyE >> definefont pop
      /A findfont /Encoding get 65 /Alpha put
      /B << /Encoding MyE >> definefont pop
    PS
    custom = standard.with_overrides(65 => "Alpha")
    expected = [font("A", :embedded, font_type: 1, encoding: custom),
                font("B", :embedded, encoding: custom)]
    expect(inventory(source)).to eq(expected)
  end

  [
    "0 1 255 { MyEnc exch /space put } for",
    "true { MyEnc 65 /Alpha put } if",
    "true { MyEnc 65 /Alpha put } {} ifelse",
    "false {} { MyEnc 65 /Alpha put } ifelse",
    "2 { MyEnc 65 /Alpha put } repeat",
    "{ MyEnc 65 /Alpha put exit } loop",
    "[65 66] { MyEnc exch /space put } forall",
    "true { 2 { MyEnc 65 [/Alpha /Beta] putinterval } repeat } if",
  ].each do |statement|
    it "invalidates the shared vector for #{statement}" do
      source = <<~PS
        /MyEnc StandardEncoding 256 array copy def
        /Alias MyEnc def
        /Other MyEnc 256 array copy def
        #{statement}
        /F << /FontType 1 /Encoding MyEnc >> definefont pop
        /G << /Encoding Alias >> definefont pop
        /H << /Encoding Other >> definefont pop
      PS
      expected = [font("F", :embedded, font_type: 1), font("G", :embedded),
                  font("H", :embedded, encoding: standard)]
      expect(inventory(source)).to eq(expected)
    end
  end

  it "preserves a vector when literal control operands skip the writes" do
    source = <<~PS
      /MyEnc StandardEncoding 256 array copy def
      false { MyEnc 65 /Alpha put } if
      true {} { MyEnc 65 /Alpha put } ifelse
      false { MyEnc 65 /Alpha put } {} ifelse
      0 { MyEnc 65 /Alpha put } repeat
      /F << /Encoding MyEnc >> definefont pop
    PS
    expect(inventory(source)).to eq([font("F", :embedded, encoding: standard)])
  end

  it "updates the shared array fetched by load" do
    source = <<~PS
      /MyEnc StandardEncoding 256 array copy def
      /MyEnc load 65 /Alpha put
      /F << /FontType 1 /Encoding MyEnc >> definefont pop
    PS
    encoding = inventory(source).first.fetch(:encoding)
    expect(encoding.glyph_names("AB")).to eq(%w[Alpha B])
  end

  it "invalidates only the vector rolled under computed put operands" do
    source = <<~PS
      /MyEnc StandardEncoding 256 array copy def
      /Other MyEnc 256 array copy def
      [65 /Alpha 66 /Beta] aload pop
      MyEnc 3 1 roll put MyEnc 3 1 roll put
      /F << /FontType 1 /Encoding MyEnc >> definefont pop
      /G << /Encoding Other >> definefont pop
    PS
    expected = [font("F", :embedded, font_type: 1),
                font("G", :embedded, encoding: standard)]
    expect(inventory(source)).to eq(expected)
  end

  it "traces a loaded array through a negative roll" do
    source = <<~PS
      /MyEnc StandardEncoding 256 array copy def
      /Alpha /MyEnc load 65 3 -1 roll put
      /F << /Encoding MyEnc >> definefont pop
    PS
    expect(inventory(source)).to eq([font("F", :embedded)])
  end

  it "clears an unresolved replacement encoding and preserves references" do
    source = <<~PS
      /F << /FontType 1 /Encoding StandardEncoding >> definefont pop
      /G << /FontType 1 /Encoding ISOLatin1Encoding >> definefont pop
      /F << /FontType 1 /Encoding unknownthing >> definefont pop
      /G findfont pop
    PS
    expected = [font("F", :embedded, font_type: 1),
                font("G", :embedded, font_type: 1, encoding: latin1)]
    expect(inventory(source)).to eq(expected)
  end

  it "rebinds the nearest encoding with store without changing aliases" do
    source = <<~PS
      /MyE StandardEncoding def
      /Old MyE def
      5 dict begin /MyE ISOLatin1Encoding store end
      /A << /Encoding MyE >> definefont pop
      /B << /Encoding Old >> definefont pop
    PS
    expected = [font("A", :embedded, encoding: latin1),
                font("B", :embedded, encoding: standard)]
    expect(inventory(source)).to eq(expected)
  end

  it "clears only the rebound name when store has a computed value" do
    source = <<~PS
      /MyE StandardEncoding def
      /Old MyE def
      /MyE [ISOLatin1Encoding] 0 get store
      /A << /Encoding MyE >> definefont pop
      /B << /Encoding Old >> definefont pop
    PS
    expected = [font("A", :embedded), font("B", :embedded, encoding: standard)]
    expect(inventory(source)).to eq(expected)
  end

  it "applies overlapping inline interval and single writes in source order" do
    source = <<~PS
      /MyE StandardEncoding 256 array copy
        dup 65 [/Alpha /Beta] putinterval dup 66 /Gamma put def
      /A << /Encoding MyE >> definefont pop
    PS
    encoding = inventory(source).first.fetch(:encoding)
    expect(encoding.glyph_names("ABC")).to eq(%w[Alpha Gamma C])
  end

  it "writes through a duplicated alias to the shared array" do
    source = <<~PS
      /Local StandardEncoding 256 array copy def
      /Alias Local def
      Alias dup 65 /Alpha put pop
      /A << /Encoding Local >> definefont pop
      /B << /Encoding Alias >> definefont pop
    PS
    custom = standard.with_overrides(65 => "Alpha")
    expected = [font("A", :embedded, encoding: custom),
                font("B", :embedded, encoding: custom)]
    expect(inventory(source)).to eq(expected)
  end

  it "tracks successive puts on the array retained by dup" do
    source = <<~PS
      /Local StandardEncoding 256 array copy def
      /Alias Local def
      Alias dup 65 /Alpha put dup 66 /Beta put pop
      /A << /Encoding Local >> definefont pop
    PS
    encoding = inventory(source).first.fetch(:encoding)
    expect(encoding.glyph_names("ABC")).to eq(%w[Alpha Beta C])
  end

  ["64 1 add /Alpha", "65 (Alpha) cvn"].each do |args|
    it "invalidates both names after Alias dup #{args} put pop" do
      source = <<~PS
        /Local StandardEncoding 256 array copy def
        /Alias Local def
        /Separate Alias 256 array copy def
        Alias dup #{args} put pop
        /A << /Encoding Local >> definefont pop
        /B << /Encoding Alias >> definefont pop
        /C << /Encoding Separate >> definefont pop
      PS
      expected = [font("A", :embedded), font("B", :embedded),
                  font("C", :embedded, encoding: standard)]
      expect(inventory(source)).to eq(expected)
    end
  end

  ["64 1 add /Alpha", "32 dup add /Alpha", "65 (Alpha) cvn",
   "65 [/Alpha] 0 get"].each do |args|
    it "invalidates the target and its aliases for a computed put (#{args})" do
      source = <<~PS
        /Encoding StandardEncoding 256 array copy def
        /Alias Encoding def
        /Other Encoding 256 array copy def
        Encoding #{args} put
        /A << /Encoding Encoding >> definefont pop
        /B << /Encoding Alias >> definefont pop
        /C << /Encoding Other >> definefont pop
      PS
      expected = [font("A", :embedded), font("B", :embedded),
                  font("C", :embedded, encoding: standard)]
      expect(inventory(source)).to eq(expected)
    end
  end

  it "does not invalidate the source of a computed write to a copy" do
    source = <<~PS
      /Local StandardEncoding 256 array copy def
      /Copy Local 256 array copy dup 65 (Alpha) cvn put def
      /A << /Encoding Copy >> definefont pop
      /B << /Encoding Local >> definefont pop
    PS
    expected = [font("A", :embedded), font("B", :embedded, encoding: standard)]
    expect(inventory(source)).to eq(expected)
  end

  it "carries named encodings from the prolog across DSC font boundaries" do
    source = <<~PS
      /MyEncoding ISOLatin1Encoding def
      %%BeginResource: font A
      /FontType 1 def /Encoding MyEncoding def
      %%EndResource
      %%BeginFont: B
      10 dict begin /Encoding MyEncoding def currentdict end
      %%EndFont
    PS
    expected = [font("A", :embedded, font_type: 1, encoding: latin1),
                font("B", :embedded, encoding: latin1)]
    expect(inventory(source)).to eq(expected)
  end

  it "keeps resource fields and local definitions out of later resources" do
    source = <<~PS
      %%BeginResource: font A
      /FontType 1 def /Encoding StandardEncoding def
      10 dict begin /Local ISOLatin1Encoding def end
      %%EndResource
      %%BeginResource: font B
      %%EndResource
      /C << /Encoding Local >> definefont pop
    PS
    expected = [font("A", :embedded, font_type: 1, encoding: standard),
                font("B", :embedded), font("C", :embedded)]
    expect(inventory(source)).to eq(expected)
  end

  it "leaves computed, malformed and out-of-range encodings unresolved" do
    source = <<~PS
      /A << /Encoding makeEncoding >> definefont pop
      /B << /Encoding [/foo computeGlyph] >> definefont pop
      /C 10 dict dup begin
        /Encoding StandardEncoding 256 array copy dup -1 /oops put def
      end definefont pop
      /D 10 dict dup begin
        /Encoding StandardEncoding 256 array copy def
        Encoding 65 computeGlyph put
      end definefont pop
    PS
    expect(inventory(source)).to eq(%w[A B C D].map { |n| font(n, :embedded) })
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
