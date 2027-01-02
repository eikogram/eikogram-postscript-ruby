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

  it "loads literal elements in order below the array itself" do
    body = Eikogram::Ps.parse("[/key 42] aload pop def").body

    expect(body.last.key).to equal(body.first[0])
    expect(body.last.value).to equal(body.first[1])
  end

  it "loads the result of an array expression and preserves its source" do
    source = "%!PS-Adobe-3.0\n%%Creator: Eikogram::Ps\n%%LanguageLevel: 3\n" \
             "%%EndComments\n[ /key 1 2 add ]\naload\npop\ndef\n" \
             "showpage\n%%EOF\n"
    program = Eikogram::Ps.parse(source)
    array, _, _, definition = program.body

    expect(definition.key).to equal(array[0])
    expect(definition.value).to have_attributes(operator_keyword: "add",
                                                integer_value: 3)
    expect(Eikogram::Ps.serialize(program)).to eq(source)
  end

  it "loads the computed values of nested arrays in stack order" do
    body = Eikogram::Ps.parse("[[42 /key exch]] aload pop aload pop def").body

    expect(body.last.key).to equal(body.first[0][1])
    expect(body.last.value).to equal(body.first[0][0])
  end

  it "preserves computed array values across cvx and cvlit" do
    source = "[/key 1 2 add] cvx cvlit aload pop def"
    body = Eikogram::Ps.parse(source).body

    expect(body.last.key).to equal(body.first[0])
    expect(body.last.value.integer_value).to eq(3)
  end

  it "restores a procedure and its name from a packed array" do
    body = Eikogram::Ps.parse("/p { stop } 2 packedarray aload pop def p").body

    expect(body[-2]).to have_attributes(key: body[0], value: body[1])
    expect(body.last).to be_a(Eikogram::Ps::Model::InvokeProcedure)
    expect(body.last.procedure).to equal(body[1])
  end

  it "keeps the contents of distinct packed arrays separate" do
    source = "/a 1 2 packedarray /b 2 2 packedarray aload pop def aload pop def"
    body = Eikogram::Ps.parse(source).body

    expect(body[-4]).to have_attributes(key: body[4], value: body[5])
    expect(body.last).to have_attributes(key: body[0], value: body[1])
  end

  ["[1 2 add 4]", "3 4 2 packedarray"].each do |array|
    it "counts the same values that aload would load from #{array}" do
      body = Eikogram::Ps.parse("#{array} length array").body

      expect(body.last.count).to eq(2)
    end
  end

  it "retains the computed array size and random seed" do
    body = Eikogram::Ps.parse("1 2 add array (42) cvi srand").body

    expect(body[3].count).to eq(3)
    expect(body.last.seed).to eq(42)
  end

  it "returns the original array above its loaded elements" do
    body = Eikogram::Ps.parse("/key [] aload def").body

    expect(body.last.key).to equal(body.first)
    expect(body.last.value).to equal(body[1])
  end

  it "loads a procedure's elements after conversion to a literal array" do
    body = Eikogram::Ps.parse("{ /key 42 } cvlit aload pop def").body

    expect(body.last.key).to equal(body.first.body[0])
    expect(body.last.value).to equal(body.first.body[1])
  end

  it "packs elements in order and preserves the preceding key" do
    program = Eikogram::Ps.parse("/key 10 20 2 packedarray def")
    packed, definition = program.body.last(2)

    expect(packed.count).to eq(2)
    expect(packed.elements).to eq(program.body[1..2])
    expect(definition.key).to equal(program.body.first)
  end

  ["1 1 add", "3 1 xor", "(2) cvi", "count 1 sub"].each do |expr|
    it "packs exactly the number of elements computed by #{expr}" do
      body = Eikogram::Ps.parse("/key 10 20 #{expr} packedarray def").body
      packed, definition = body.last(2)

      expect(packed.count).to eq(2)
      expect(packed.elements).to eq(body[1..2])
      expect(definition.key).to equal(body.first)
      expect(definition.value.operator_keyword).to eq("packedarray")
    end
  end

  it "leaves earlier operands alone for a computed zero packedarray count" do
    body = Eikogram::Ps.parse("/key 1 1 sub packedarray def").body

    expect(body[-2]).to have_attributes(count: 0, elements: [])
    expect(body.last.key).to equal(body.first)
  end

  it "bounds repeated doubling of the parse stack by count copy" do
    source = "1 #{'count copy ' * 17}"

    expect { Eikogram::Ps.parse(source) }
      .to raise_error(Eikogram::Ps::SizeLimitError, /operand/)
  end

  it "allows the last budgeted copy and rejects the next before pushing" do
    stack = Eikogram::Ps::Source::OperandStack.new
    stack.push(42)
    16.times { stack.copy(stack.length) }
    stack.copy(1)

    expect(stack.length).to eq(65_537)
    expect { stack.copy(1) }.to raise_error(Eikogram::Ps::SizeLimitError)
    expect(stack.length).to eq(65_537)
  end

  it "shares the operand expansion limit across nested parse stacks" do
    procedure = "{ 1 #{'count copy ' * 16}count packedarray }"

    expect { Eikogram::Ps.parse(procedure * 2) }
      .to raise_error(Eikogram::Ps::SizeLimitError, /operand/)
  end

  it "charges repeated aload and copy to the same expansion limit" do
    source = "1 #{'count copy ' * 16}[1 2 3 4] #{'aload ' * 16}"

    expect { Eikogram::Ps.parse(source) }
      .to raise_error(Eikogram::Ps::SizeLimitError, /operand/)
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

  [
    ["-2 abs", "pop pop"],
    ["1 3 sub abs", "pop pop"],
    ["-2 neg", "pop pop"],
    ["2 ceiling", "pop pop"],
    ["2 floor", "pop pop"],
    ["2 round", "pop pop"],
    ["2 truncate", "pop pop"],
    ["2.5 cvi", "pop pop"],
    ["(2) cvi", "pop pop"],
    ["1 1 bitshift", "pop pop"],
    ["4 -1 bitshift", "pop pop"],
    ["1 1 add", "pop pop"],
    ["1 1 sub", ""],
    ["1 2 mul", "pop pop"],
    ["1 2 add 1 sub", "pop pop"],
    ["count", "pop pop"],
    ["[1 2] length", "pop pop"],
    ["(ab) length", "pop pop"],
    ["4 2 idiv", "pop pop"],
    ["5 3 mod", "pop pop"],
  ].each do |count, pops|
    it "preserves the original operands after #{count} copy #{pops}" do
      body = Eikogram::Ps.parse("/k 42 #{count} copy #{pops} def").body

      expect(body.last.key).to equal(body.first)
      expect(body.last.value).to equal(body[1])
    end
  end

  it "copies the original objects in order for a computed count" do
    body = Eikogram::Ps.parse("/k 42 1 1 add copy def def").body

    expect(body[-2]).to have_attributes(key: body.first, value: body[1])
    expect(body.last).to have_attributes(key: body.first, value: body[1])
  end

  ["3 2 and", "0 2 or", "3 1 xor", "-3 not", "1 2 add 1 xor"].each do |expr|
    it "copies both operands using the integer result of #{expr}" do
      body = Eikogram::Ps.parse("/k 42 #{expr} copy def def").body
      copy, copied, original = body.last(3)

      expect(copy.count).to have_attributes(operator_keyword: expr.split.last,
                                            integer_value: 2)
      expect(copied).to have_attributes(key: body.first, value: body[1])
      expect(original).to have_attributes(key: body.first, value: body[1])
    end
  end

  ["1 2 and", "0 0 or", "3 3 xor", "-1 not"].each do |expression|
    it "preserves the original binding when #{expression} yields zero" do
      body = Eikogram::Ps.parse("/k 42 #{expression} copy def").body

      expect(body[-2].count.integer_value).to eq(0)
      expect(body.last).to have_attributes(key: body.first, value: body[1])
    end
  end

  [
    "rand not",
    "rand rrand or",
    "rand not 1 and",
    "countdictstack",
    "currentdict maxlength",
  ].each do |expr|
    it "preserves the original operands for an unresolved #{expr} count" do
      body = Eikogram::Ps.parse("/k 42 #{expr} copy def").body

      expect(body[-2].count).to have_attributes(
        operator_keyword: expr.split.last, integer_value: nil,
      )
      expect(body.last).to have_attributes(key: body.first, value: body[1])
    end
  end

  [
    "true false and",
    "true false or",
    "true false xor",
    "false not",
  ].each do |expr|
    it "keeps the boolean result of #{expr} distinct from integer counts" do
      result = Eikogram::Ps.parse("/k #{expr} def").body.last.value

      expect(result.operator_keyword).to eq(expr.split.last)
      expect(result.result_type).not_to eq(:integer)
      expect(result.integer_value).to be_nil
    end
  end

  it "keeps the count producer and both copies after abs" do
    body = Eikogram::Ps.parse("/k 42 -2 abs copy def def").body
    copy, copied, original = body.last(3)

    expect(copy.count).to have_attributes(operator_keyword: "abs",
                                          integer_value: 2)
    expect(copied).to have_attributes(key: body.first, value: body[1])
    expect(original).to have_attributes(key: body.first, value: body[1])
  end

  it "keeps an unresolved abs count distinct from a known zero" do
    body = Eikogram::Ps.parse("rand abs copy 0 abs copy").body

    expect(body[2].count.integer_value).to be_nil
    expect(body.last.count.integer_value).to eq(0)
  end

  it "leaves an overflowing absolute value unresolved" do
    body = Eikogram::Ps.parse("-2147483648 abs copy").body

    expect(body.last.count.integer_value).to be_nil
  end

  it "uses the depth of the nearest mark for counttomark copy" do
    source = "mark 1 mark /key 42 counttomark copy def def"
    body = Eikogram::Ps.parse(source).body

    expect(body[-2]).to have_attributes(key: body[3], value: body[4])
    expect(body.last).to have_attributes(key: body[3], value: body[4])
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

  [
    "/p { 10 10 moveto } cvx def p",
    "/p cvx { 10 10 moveto } def p",
    "/p cvlit { 10 10 moveto } def p",
    "/p { 10 10 moveto } bind cvx def p",
  ].each do |source|
    it "retains the procedure binding in #{source}" do
      body = Eikogram::Ps.parse(source).body
      invocation = body.last
      procedure = body.grep(Eikogram::Ps::Model::Literals::Procedure).first

      expect(invocation).to be_a(Eikogram::Ps::Model::InvokeProcedure)
      expect(invocation.name).to eq("p")
      expect(invocation.procedure).to equal(procedure)
    end
  end

  it "passes the original executable procedure to exec" do
    body = Eikogram::Ps.parse("{ 10 10 moveto } cvx exec").body

    expect(body.last.operand).to equal(body.first)
  end

  it "binds a cvlit procedure as a literal array" do
    body = Eikogram::Ps.parse("/p { stop } cvlit def p").body

    expect(body[-2].value).to be_a(Eikogram::Ps::Model::Literals::ArrayLiteral)
    expect(body[-2].value.elements).to eq(body[1].body)
    expect(body.last).not_to be_a(Eikogram::Ps::Model::InvokeProcedure)
  end

  it "restores the executable procedure when cvx follows cvlit" do
    body = Eikogram::Ps.parse("/p { stop } cvlit cvx def p").body

    expect(body[-3].operand).to be_a(Eikogram::Ps::Model::Literals::ArrayLiteral)
    expect(body.last.procedure.body).to eq(body[1].body)
  end

  it "passes the original executable procedure to for" do
    body = Eikogram::Ps.parse("1 1 3 { pop } cvx for").body

    expect(body.last.body).to equal(body[3])
  end

  it "changes the execution attribute without rewriting the source name" do
    body = Eikogram::Ps.parse("/p cvx cvlit exec").body

    expect(body.first).to be_literal
    expect(body[2].operand).to be_executable
    expect(body.last.operand).to be_literal
  end

  [
    "(a) 3 string cvx",
    "(ab) 2 string exch",
    "(a) /d load",
    "(a) dup",
    "(a) (bc) 0 1 getinterval",
  ].each do |operands|
    it "consumes both composites in #{operands} copy" do
      body = Eikogram::Ps.parse("/k #{operands} copy def").body
      copy, definition = body.last(2)

      expect(copy.count).to be_nil
      expect(copy.source).not_to be_nil
      expect(copy.destination).not_to be_nil
      expect(definition.key).to equal(body.first)
    end
  end

  it "records the exchanged copy operands in source and destination order" do
    body = Eikogram::Ps.parse("(ab) 2 string exch copy").body

    expect(body.last.source.operator_keyword).to eq("string")
    expect(body.last.destination).to equal(body.first)
  end

  it "retains both references to the duplicated composite" do
    body = Eikogram::Ps.parse("(a) dup copy").body

    expect(body.last.source).to equal(body.first)
    expect(body.last.destination).to equal(body.first)
  end

  it "keeps a computed numeric copy count separate from the source" do
    body = Eikogram::Ps.parse("/k (a) 1 1 add copy pop pop def").body

    expect(body[-4].count.operator_keyword).to eq("add")
    expect(body.last.key).to equal(body.first)
    expect(body.last.value).to equal(body[1])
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

  ["(p)", "<70>"].each do |string|
    it "uses the name from #{string} cvn when removing a procedure" do
      source = "/p { stop } def currentdict #{string} cvn undef p"
      body = Eikogram::Ps.parse(source).body

      expect(body[-2].key).to eq(body.first)
      expect(body.last).to be_a(Eikogram::Ps::Model::UnknownOperator)
    end
  end

  it "uses distinct converted names for procedure definitions" do
    source = "(p) cvn { stop } def (q) cvn { pop } def p q"
    body = Eikogram::Ps.parse(source).body

    expect(body[-2].procedure).to equal(body[2])
    expect(body.last.procedure).to equal(body[6])
  end

  it "stops resolving a procedure removed from the current dictionary" do
    body = Eikogram::Ps.parse("/p { stop } def p currentdict /p undef p").body

    expect(body[3]).to be_a(Eikogram::Ps::Model::InvokeProcedure)
    expect(body.last).to be_a(Eikogram::Ps::Model::UnknownOperator)
  end

  it "restores a built-in operator after removing its user definition" do
    source = "/pop { stop } def currentdict /pop undef pop"
    body = Eikogram::Ps.parse(source).body

    expect(body.last).to be_a(described_class::Pop)
  end

  it "retains a procedure when undef targets another dictionary" do
    body = Eikogram::Ps.parse("/p { stop } def 1 dict /p undef p").body

    expect(body.last.procedure).to equal(body[1])
  end

  it "removes a top-level procedure through userdict" do
    body = Eikogram::Ps.parse("/p { stop } def userdict /p undef p").body

    expect(body.last).to be_a(Eikogram::Ps::Model::UnknownOperator)
  end

  it "resolves a saved dictionary name when applying undef" do
    source = "/p { stop } def /d currentdict def d /p undef p"
    body = Eikogram::Ps.parse(source).body

    expect(body.last).to be_a(Eikogram::Ps::Model::UnknownOperator)
  end

  it "removes a procedure before the same dictionary is reopened" do
    source = "/d 1 dict def d begin /p { stop } def end " \
             "d begin p end d /p undef d begin p end"
    body = Eikogram::Ps.parse(source).body

    expect(body[12]).to be_a(Eikogram::Ps::Model::InvokeProcedure)
    expect(body[-2]).to be_a(Eikogram::Ps::Model::UnknownOperator)
  end

  ["1 dict", "<< >>"].each do |dictionary|
    it "keeps procedures when load reopens #{dictionary}" do
      source = "/d #{dictionary} def d begin /p { stop } def end " \
               "/d load begin p end"
      body = Eikogram::Ps.parse(source).body
      procedure = body.grep(Eikogram::Ps::Model::Literals::Procedure).first

      expect(body[-4]).to be_a(Eikogram::Ps::Model::Operators::Dictionary::Load)
      expect(body[-2]).to be_a(Eikogram::Ps::Model::InvokeProcedure)
      expect(body[-2].procedure).to equal(procedure)
    end
  end

  it "shares definitions and removals across separate loads of a dictionary" do
    source = "/d 1 dict def /d load begin /p { stop } def end " \
             "d begin p end /d load begin p end /d load /p undef d begin p end"
    body = Eikogram::Ps.parse(source).body

    expect(body.grep(Eikogram::Ps::Model::InvokeProcedure).map(&:name))
      .to eq(%w[p p])
    expect(body[-2]).to be_a(Eikogram::Ps::Model::UnknownOperator)
  end

  it "uses the nearest dictionary binding when load resolves a shadowed name" do
    source = "/d 1 dict def d begin /p { stop } def end " \
             "1 dict begin /d << /p { pop } >> def /d load begin p end end " \
             "/d load begin p end"
    body = Eikogram::Ps.parse(source).body
    calls = body.grep(Eikogram::Ps::Model::InvokeProcedure)

    expect(calls.map { |call| call.procedure.body.first.keyword })
      .to eq(%w[pop stop])
  end

  it "exposes the outer procedure when undef removes an inner definition" do
    source = "/p { stop } def 1 dict begin /p { pop } def " \
             "currentdict /p undef p end p"
    body = Eikogram::Ps.parse(source).body

    expect(body[-3].procedure).to equal(body[1])
    expect(body.last.procedure).to equal(body[1])
  end

  it "removes a binding from the dictionary saved before begin" do
    source = "/p { stop } def currentdict 1 dict begin " \
             "/p { pop } def /p undef p end p"
    body = Eikogram::Ps.parse(source).body

    expect(body[-3].procedure).to equal(body[8])
    expect(body.last).to be_a(Eikogram::Ps::Model::UnknownOperator)
  end

  it "leaves just false on a failed where lookup" do
    body = Eikogram::Ps.parse("/key /missing where def").body

    expect(body.last.key).to equal(body.first)
    expect(body.last.value.operator_keyword).to eq("false")
  end

  it "returns the defining dictionary below true for a successful where" do
    source = "/p { stop } def 1 dict begin /p where pop /p undef end p"
    body = Eikogram::Ps.parse(source).body

    expect(body.last).to be_a(Eikogram::Ps::Model::UnknownOperator)
  end

  it "reports false once the matching procedure has been removed" do
    source = "/p { stop } def currentdict /p undef /key /p where def"
    body = Eikogram::Ps.parse(source).body

    expect(body.last.key.value).to eq("key")
    expect(body.last.value.operator_keyword).to eq("false")
  end

  it "leaves a dictionary and true for a built-in name" do
    body = Eikogram::Ps.parse("/key 42 /pop where def def").body

    expect(body[-2].key.operator_keyword).to eq("where")
    expect(body[-2].value.operator_keyword).to eq("true")
    expect(body.last).to have_attributes(key: body.first, value: body[1])
  end
end
