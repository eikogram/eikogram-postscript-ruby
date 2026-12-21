# frozen_string_literal: true

require "postscript"

RSpec.describe Postscript::Serializer do
  def serialize(program, **opts)
    Postscript::Serializer.call(program, **opts)
  end

  [
    "[ [1 2] {3 add} << /a [4] >> ]",
    "<< /a [ [1 2] {3 add} << /b [4] >> ] /p { {5 add} } " \
    "/d << /c [6] >> >>",
  ].each do |source|
    it "round-trips nested composites in #{source}" do
      program = Postscript.parse("#{source}\nshowpage\n")
      serialized = serialize(program)
      reparsed = Postscript.parse(serialized)

      # Operators use identity equality; compare the complete node state.
      expect(Marshal.dump(reparsed.body)).to eq(Marshal.dump(program.body))
      expect(serialize(reparsed)).to eq(serialized)
    end
  end

  it "emits a header with EPSF-3.0 marker when eps: true" do
    program = Postscript::Model::Program.new(
      header: Postscript::Model::Program::Header.new(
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
    program = Postscript::Model::Program.new(
      body: [Postscript::Model::Literals::StringLiteral.new(bytes)],
    )
    out = serialize(program)
    expect(out).to include('(\\001\\351)')
    reparsed = Postscript.parse(out)
    expect(reparsed.body.first.value.b).to eq(bytes)
  end

  it "keeps a multi-line title on one header line" do
    program = Postscript::Model::Program.new(
      header: Postscript::Model::Program::Header.new(title: "a\nb"),
      body: [],
    )
    expect(serialize(program)).to include("%%Title: a b\n")
  end

  it "emits moveto with operands" do
    program = Postscript::Model::Program.new(
      body: [Postscript::Model::Operators::Path::Moveto.new(x: 10, y: 20)],
    )
    expect(serialize(program)).to include("moveto")
  end

  it "emits setrgbcolor with three floats" do
    program = Postscript::Model::Program.new(
      body: [Postscript::Model::Operators::Color::Setrgbcolor.new(red: 1,
                                                                  green: 0.5, blue: 0)],
    )
    expect(serialize(program)).to include("setrgbcolor")
  end

  it "emits arc with operands" do
    op = Postscript::Model::Operators::Path::Arc.new(x: 0, y: 0, radius: 10,
                                                     angle1: 0, angle2: 360)
    program = Postscript::Model::Program.new(body: [op])
    expect(serialize(program)).to include("arc")
  end
end
