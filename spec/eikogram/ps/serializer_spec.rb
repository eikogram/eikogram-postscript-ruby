# frozen_string_literal: true

require "eikogram/ps"

RSpec.describe Eikogram::Ps::Serializer do
  it "omits header and body creation dates only in canonical mode" do
    source = "%%CreationDate: yesterday\n%%+ UTC\n%%EndComments\n" \
             "%%CreationDate: today\nshowpage\n"
    program = Eikogram::Ps.parse(source)

    expect(described_class.call(program, canonical: true))
      .to eq(described_class.call(Eikogram::Ps.parse("showpage\n")))
    expect(described_class.call(program)).to include("yesterday", "UTC", "today")
  end

  def serialize(program, **opts)
    Eikogram::Ps::Serializer.call(program, **opts)
  end

  [" ", "\t"].product(%i[header body]).each do |separator, location|
    it "omits a colon-less #{location} date after #{separator.inspect}" do
      date = "%%CreationDate#{separator}2024-01-01\n%%+ 12:00\n%%+ UTC\n"
      header = "%!PS\n%%CreationDateSource: Writer\n"
      body = "%%EndComments\nshowpage\n"
      suffix = "%%Vendor: retained\n"
      source = location == :header ? header + date + body : header + body + date
      program = Eikogram::Ps.parse(source + suffix)
      clean = Eikogram::Ps.parse(header + body + suffix)

      expect(serialize(program, canonical: true)).to eq(serialize(clean))
      expect(serialize(program)).to include(date)
    end
  end

  [
    "<< /a 1 2 add /b 3 >> pop",
    "<< /b 3 /a 1 2 add >> pop",
    "[ /ICCBased << /N 3 /DataSource currentfile 0 (EOD) /SubFileDecode filter >> ] setcolorspace",
    "[ /ICCBased << /DataSource currentfile 0 (EOD) /SubFileDecode filter /N 3 >> ] setcolorspace",
    "<< /a 1 /a 2 add /b /name >> pop",
  ].each do |source|
    it "preserves dictionary expressions in #{source}" do
      serialized = serialize(Eikogram::Ps.parse(source))
      expect(serialized.split.join(" ")).to include(source)
      expect(serialize(Eikogram::Ps.parse(serialized))).to eq(serialized)
    end
  end

  [
    "[ [1 2] {3 add} << /a [4] >> ]",
    "<< /a [ [1 2] {3 add} << /b [4] >> ] /p { {5 add} } " \
    "/d << /c [6] >> >>",
  ].each do |source|
    it "round-trips nested composites in #{source}" do
      program = Eikogram::Ps.parse("#{source}\nshowpage\n")
      serialized = serialize(program)
      reparsed = Eikogram::Ps.parse(serialized)

      # Operators use identity equality; compare the complete node state.
      expect(Marshal.dump(reparsed.body)).to eq(Marshal.dump(program.body))
      expect(serialize(reparsed)).to eq(serialized)
    end
  end

  it "keeps an unmodeled top-level operator through parse, serialize, parse" do
    program = Eikogram::Ps.parse("0 0 moveto\nucachestatus\nshowpage\n")
    serialized = serialize(program)
    reparsed = Eikogram::Ps.parse(serialized)

    expect(serialized).to match(/^ucachestatus$/)
    expect(serialized).not_to include("unhandled operator")
    expect(serialize(reparsed)).to eq(serialized)
  end

  it "counts an unmodeled top-level operator as unknown" do
    program = Eikogram::Ps.parse("0 0 moveto\nucachestatus\nshowpage\n")
    reparsed = Eikogram::Ps.parse(serialize(program))

    expect(program.unknown_operators(include_unmodeled: true))
      .to eq("ucachestatus" => 1)
    expect(reparsed.unknown_operators(include_unmodeled: true))
      .to eq("ucachestatus" => 1)
    expect(program.unknown_operators).to be_empty
    expect(reparsed.unknown_operators).to eq(program.unknown_operators)
  end

  it "keeps unknown operators after dictionary values in source order" do
    program = Eikogram::Ps.parse("<< /A 1 frob >> pop")
    expect(program.unknown_operators).to eq("frob" => 1)
    expect(serialize(program)).to match(%r{<<\s+/A 1\s+frob\s+>>\s+pop})
    expect(Eikogram::Ps.parse(serialize(program)).unknown_operators)
      .to eq("frob" => 1)
  end

  it "keeps bind between a dictionary procedure and the next key" do
    source = "<< /PageSize [612 792] /BeginPage { pop } bind /Copies 2 >> setpagedevice"
    program = Eikogram::Ps.parse(source)
    expect(program.body.first["Copies"].value).to eq(2)
    expect(serialize(program)).to match(%r{/BeginPage \{ pop \}\s+bind\s+/Copies\s+2})
  end

  it "keeps operators between entries of a nested dictionary" do
    program = Eikogram::Ps.parse("[ << /A 1 frob /B 2 >> ]")
    expect(serialize(program)).to include("[ << /A 1 frob /B 2 >> ]")
  end

  it "emits a header with EPSF-3.0 marker when eps: true" do
    program = Eikogram::Ps::Model::Program.new(
      header: Eikogram::Ps::Model::Program::Header.new(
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
    program = Eikogram::Ps::Model::Program.new(
      body: [Eikogram::Ps::Model::Literals::StringLiteral.new(bytes)],
    )
    out = serialize(program)
    expect(out).to include('(\\001\\351)')
    reparsed = Eikogram::Ps.parse(out)
    expect(reparsed.body.first.value.b).to eq(bytes)
  end

  it "keeps a multi-line title inside one DSC comment" do
    program = Eikogram::Ps::Model::Program.new(
      header: Eikogram::Ps::Model::Program::Header.new(
        title: "a\nb\r\nc\rd",
      ),
      body: [],
    )
    expect(serialize(program))
      .to include("%%Title: a\n%%+ b\n%%+ c\n%%+ d\n%%LanguageLevel:")
  end

  it "emits moveto with operands" do
    program = Eikogram::Ps::Model::Program.new(
      body: [Eikogram::Ps::Model::Operators::Path::Moveto.new(x: 10, y: 20)],
    )
    expect(serialize(program)).to include("moveto")
  end

  it "emits setrgbcolor with three floats" do
    program = Eikogram::Ps::Model::Program.new(
      body: [Eikogram::Ps::Model::Operators::Color::Setrgbcolor.new(red: 1,
                                                                  green: 0.5, blue: 0)],
    )
    expect(serialize(program)).to include("setrgbcolor")
  end

  it "emits arc with operands" do
    op = Eikogram::Ps::Model::Operators::Path::Arc.new(x: 0, y: 0, radius: 10,
                                                     angle1: 0, angle2: 360)
    program = Eikogram::Ps::Model::Program.new(body: [op])
    expect(serialize(program)).to include("arc")
  end
end
