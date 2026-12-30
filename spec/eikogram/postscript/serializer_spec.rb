# frozen_string_literal: true

require "eikogram/postscript"

RSpec.describe Eikogram::Postscript::Serializer do
  def serialize(program, **opts)
    Eikogram::Postscript::Serializer.call(program, **opts)
  end

  [
    "<< /a 1 2 add /b 3 >> pop",
    "<< /b 3 /a 1 2 add >> pop",
    "[ /ICCBased << /N 3 /DataSource currentfile 0 (EOD) /SubFileDecode filter >> ] setcolorspace",
    "[ /ICCBased << /DataSource currentfile 0 (EOD) /SubFileDecode filter /N 3 >> ] setcolorspace",
    "<< /a 1 /a 2 add /b /name >> pop",
  ].each do |source|
    it "preserves dictionary expressions in #{source}" do
      serialized = serialize(Eikogram::Postscript.parse(source))
      expect(serialized.split.join(" ")).to include(source)
      expect(serialize(Eikogram::Postscript.parse(serialized))).to eq(serialized)
    end
  end

  [
    "[ [1 2] {3 add} << /a [4] >> ]",
    "<< /a [ [1 2] {3 add} << /b [4] >> ] /p { {5 add} } " \
    "/d << /c [6] >> >>",
  ].each do |source|
    it "round-trips nested composites in #{source}" do
      program = Eikogram::Postscript.parse("#{source}\nshowpage\n")
      serialized = serialize(program)
      reparsed = Eikogram::Postscript.parse(serialized)

      # Operators use identity equality; compare the complete node state.
      expect(Marshal.dump(reparsed.body)).to eq(Marshal.dump(program.body))
      expect(serialize(reparsed)).to eq(serialized)
    end
  end

  it "keeps an unmodeled top-level operator through parse, serialize, parse" do
    program = Eikogram::Postscript.parse("0 0 moveto\nucachestatus\nshowpage\n")
    serialized = serialize(program)
    reparsed = Eikogram::Postscript.parse(serialized)

    expect(serialized).to match(/^ucachestatus$/)
    expect(serialized).not_to include("unhandled operator")
    expect(program.unknown_operators(include_unmodeled: true))
      .to eq("ucachestatus" => 1)
    expect(reparsed.unknown_operators(include_unmodeled: true))
      .to eq("ucachestatus" => 1)
    expect(program.unknown_operators).to be_empty
    expect(reparsed.unknown_operators).to eq(program.unknown_operators)
    expect(serialize(reparsed)).to eq(serialized)
  end

  it "keeps unknown operators after dictionary values in source order" do
    program = Eikogram::Postscript.parse("<< /A 1 frob >> pop")
    expect(program.unknown_operators).to eq("frob" => 1)
    expect(serialize(program)).to match(%r{<<\s+/A 1\s+frob\s+>>\s+pop})
    expect(Eikogram::Postscript.parse(serialize(program)).unknown_operators)
      .to eq("frob" => 1)
  end

  it "keeps bind between a dictionary procedure and the next key" do
    source = "<< /PageSize [612 792] /BeginPage { pop } bind /Copies 2 >> setpagedevice"
    program = Eikogram::Postscript.parse(source)
    expect(program.body.first["Copies"].value).to eq(2)
    expect(serialize(program)).to match(%r{/BeginPage \{ pop \}\s+bind\s+/Copies\s+2})
  end

  it "keeps operators between entries of a nested dictionary" do
    program = Eikogram::Postscript.parse("[ << /A 1 frob /B 2 >> ]")
    expect(serialize(program)).to include("[ << /A 1 frob /B 2 >> ]")
  end

  it "emits a header with EPSF-3.0 marker when eps: true" do
    program = Eikogram::Postscript::Model::Program.new(
      header: Eikogram::Postscript::Model::Program::Header.new(
        bounding_box: [0, 0, 100, 100], epsf: true,
      ),
      body: [],
    )
    out = serialize(program, eps: true)
    expect(out).to include("%!PS-Adobe-3.0 EPSF-3.0")
    expect(out).to include("%%BoundingBox: 0 0 100 100")
    expect(out).to include("%%EndComments")
    expect(out).to include("showpage")
    expect(out).to include("%%EOF")
  end

  it "escapes control and non-ASCII bytes as octal and re-parses them" do
    bytes = "\x01\xE9".b
    program = Eikogram::Postscript::Model::Program.new(
      body: [Eikogram::Postscript::Model::Literals::StringLiteral.new(bytes)],
    )
    out = serialize(program)
    expect(out).to include('(\\001\\351)')
    reparsed = Eikogram::Postscript.parse(out)
    expect(reparsed.body.first.value.b).to eq(bytes)
  end

  it "keeps a multi-line title inside one DSC comment" do
    program = Eikogram::Postscript::Model::Program.new(
      header: Eikogram::Postscript::Model::Program::Header.new(
        title: "a\nb\r\nc\rd",
      ),
      body: [],
    )
    expect(serialize(program))
      .to include("%%Title: a\n%%+ b\n%%+ c\n%%+ d\n%%LanguageLevel:")
  end

  it "emits moveto with operands" do
    program = Eikogram::Postscript::Model::Program.new(
      body: [Eikogram::Postscript::Model::Operators::Path::Moveto.new(x: 10, y: 20)],
    )
    expect(serialize(program)).to include("moveto")
  end

  it "emits setrgbcolor with three floats" do
    program = Eikogram::Postscript::Model::Program.new(
      body: [Eikogram::Postscript::Model::Operators::Color::Setrgbcolor.new(red: 1,
                                                                  green: 0.5, blue: 0)],
    )
    expect(serialize(program)).to include("setrgbcolor")
  end

  it "emits arc with operands" do
    op = Eikogram::Postscript::Model::Operators::Path::Arc.new(x: 0, y: 0, radius: 10,
                                                     angle1: 0, angle2: 360)
    program = Eikogram::Postscript::Model::Program.new(body: [op])
    expect(serialize(program)).to include("arc")
  end
end
