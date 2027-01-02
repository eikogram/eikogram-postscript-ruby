# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Ps::Model::Operators::Stack do
  operators = Eikogram::Ps::Model::Operators

  [
    ["[ 1 2 ]\naload", operators::Container::Aload, 1],
    ["3\narray", operators::Container::Array, 1],
    ["mark\n1\ncleartomark", operators::Stack::Cleartomark, 1],
    ["1\n2\n2\ncopy", operators::Stack::Copy, 1],
    ["mark\n1\ncounttomark", operators::Stack::Counttomark, 1],
    ["mark", operators::Stack::Mark, 1],
    ["(42)\ncvi", operators::Container::Cvi, 1],
    ["/name\ncvlit", operators::Container::Cvlit, 1],
    ["(name)\ncvn", operators::Container::Cvn, 1],
    ["(1.5)\ncvr", operators::Container::Cvr, 1],
    ["/name\ncvx", operators::Container::Cvx, 1],
    ["1\n2\n2\npackedarray", operators::Container::Packedarray, 2],
    ["(text)\nrcheck", operators::Container::Rcheck, 1],
    ["(text)\nwcheck", operators::Container::Wcheck, 1],
    ["/name\nxcheck", operators::Container::Xcheck, 1],
    ["42\ntype", operators::Container::Type, 1],
    ["true\nsetpacking", operators::Container::Setpacking, 2],
    ["currentdict\n/key\nundef", operators::Dictionary::Undef, 2],
    ["/key\nwhere", operators::Dictionary::Where, 1],
    ["stop", operators::ControlFlow::Stop, 1],
    ["rand", operators::Arithmetic::Rand, 1],
    ["rrand", operators::Arithmetic::Rrand, 1],
    ["42\nsrand", operators::Arithmetic::Srand, 1],
    ["currentglobal", operators::Container::Currentglobal, 2],
    ["false\nsetglobal", operators::Container::Setglobal, 2],
  ].each do |expression, klass, level|
    it "round-trips #{expression.split.last} at level #{level}" do
      keyword = expression.split.last
      source = "%!PS-Adobe-3.0\n%%Creator: Eikogram::Ps\n%%LanguageLevel: 3\n" \
               "%%EndComments\n#{expression}\nshowpage\n%%EOF\n"
      program = Eikogram::Ps.parse(source)
      operator = program.body.grep(klass).fetch(0)

      expect(operator).to be_instance_of(klass)
      expect(operator.keyword).to eq(keyword)
      expect(operator.language_level).to eq(level)
      expect(Eikogram::Ps.serialize(program)).to eq(source)
    end
  end

  it "packs elements in order and preserves the preceding key" do
    program = Eikogram::Ps.parse("/key 10 20 2 packedarray def")
    packed, definition = program.body.last(2)

    expect(packed.count).to eq(2)
    expect(packed.elements).to eq(program.body[1..2])
    expect(definition.key).to equal(program.body.first)
  end

  it "distinguishes a copy count from a composite destination" do
    body = Eikogram::Ps.parse("1 1 copy (a) (b) copy").body

    expect(body[2].count).to eq(1)
    expect(body.last).to have_attributes(source: body[3], destination: body[4])
  end

  it "leaves the operands below a zero copy count in place" do
    body = Eikogram::Ps.parse("/key 42 0 copy def").body

    expect(body.last.key).to equal(body[0])
    expect(body.last.value).to equal(body[1])
  end

  it "copies only the requested operands in their original order" do
    body = Eikogram::Ps.parse("/outer 99 /inner 42 2 copy def def def").body
    copied, original, outer = body.last(3)

    expect(copied).to have_attributes(key: body[2], value: body[3])
    expect(original).to have_attributes(key: body[2], value: body[3])
    expect(outer).to have_attributes(key: body[0], value: body[1])
  end

  it "leaves a single result for a composite copy" do
    body = Eikogram::Ps.parse("/key (a) (b) copy def").body

    expect(body.last.key).to equal(body.first)
    expect(body.last.value.operator_keyword).to eq("copy")
  end

  it "copies into an array constructed on the stack" do
    body = Eikogram::Ps.parse("[1 2] 2 array copy").body

    expect(body.last.source).to equal(body.first)
    expect(body.last.destination.operator_keyword).to eq("array")
  end

  it "clears through the nearest mark and leaves earlier operands in place" do
    source = "/key mark 1 mark 2 cleartomark cleartomark 3 def"
    body = Eikogram::Ps.parse(source).body

    expect(body.last.key).to equal(body.first)
    expect(body.last.value.value).to eq(3)
  end

  it "pops the key before the dictionary for undef" do
    body = Eikogram::Ps.parse("currentdict /key undef").body

    expect(body.last.key).to equal(body[1])
    expect(body.last.dict.operator_keyword).to eq("currentdict")
  end
end
