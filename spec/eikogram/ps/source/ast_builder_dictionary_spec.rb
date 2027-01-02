# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Ps::Source::AstBuilder do
  {
    "a procedure that reopens the dictionary" => [
      "/d 10 dict def d begin", "end /start { d begin } def start", "end"
    ],
    "a dictionary installed with put" => [
      "userdict /d 10 dict put d begin", "end d begin", "end"
    ],
    "a dictionary created by a where guard" => [
      "/d where { pop } { /d 10 dict def } ifelse d begin", "end d begin", "end"
    ],
    "a dictionary retrieved with get" => [
      "/a 5 dict def a /b 5 dict put a /b get begin",
      "end a /b get begin",
      "end",
    ],
    "a dictionary duplicated with index" => [
      "5 dict 0 index begin", "end begin", "end"
    ],
    "a dictionary copied into a new destination" => [
      "/d 5 dict def d begin", "end d 5 dict copy begin", "end"
    ],
    "a procedure opening a dictionary copy" => [
      "/d 5 dict def d begin", "end /start { d 5 dict copy begin } def start",
      "end"
    ],
    "an executable dictionary name" => [
      "/d 5 dict def d begin", "end /d cvx exec begin", "end"
    ],
    "a dictionary passed through cvx exec" => [
      "/d 5 dict def d begin", "end d cvx exec begin", "end"
    ],
    "a definition in systemdict" => ["systemdict begin", "end", ""],
  }.each do |description, (open_dict, reopen, close_dict)|
    context "with #{description}" do
      it "resolves the procedure in the active dictionary" do
        source = "#{open_dict} /p { 10 10 moveto } def " \
                 "#{reopen} p #{close_dict}"
        body = Eikogram::Ps.parse(source).body
        call = body[close_dict.empty? ? -1 : -2]

        expect(call).to be_a(Eikogram::Ps::Model::InvokeProcedure)
        expect(call.name).to eq("p")
        expect(call.procedure.body.last.keyword).to eq("moveto")
      end

      it "does not report a level 2 violation for a user-defined rectfill" do
        program = Eikogram::Ps.parse(<<~PS)
          %!PS-Adobe-3.0
          %%LanguageLevel: 1
          %%EndComments
          #{open_dict} /rectfill { pop pop pop pop } def
          #{reopen} 1 2 3 4 rectfill #{close_dict}
        PS

        expect(Eikogram::Ps.level_violations(program)).to be_empty
        calls = program.body.grep(Eikogram::Ps::Model::InvokeProcedure)
        expect(calls.last.name).to eq("rectfill")
      end
    end
  end

  it "keeps copied bindings on the destination independently of the source" do
    source = "/src 5 dict def /dst 5 dict def src /p { stop } put " \
             "src dst copy pop src /p undef dst begin p end src begin p end"
    body = Eikogram::Ps.parse(source).body

    expect(body[-6]).to be_a(Eikogram::Ps::Model::InvokeProcedure)
    expect(body[-2]).to be_a(Eikogram::Ps::Model::UnknownOperator)
  end

  it "charges only new dictionary entries when copying over existing keys" do
    entries = Array.new(128) { |n| "/k#{n} #{n}" }.join(" ")
    copies = "src dst copy pop\n" * 1024
    source = "/src << #{entries} >> def /dst 128 dict def\n" \
             "#{copies}dst /k42 get 0 moveto"

    expect(Eikogram::Ps.parse(source).body.last.x).to eq(42.0)
  end

  it "uses a variable's value as the copy count above both coordinates" do
    body = Eikogram::Ps.parse("/n 2 def 10 20 n copy moveto").body

    expect(body.last).to have_attributes(x: 10.0, y: 20.0)
    expect(body[-2].count).to eq(2)
  end

  it "retains both the original operands and the copies for a named count" do
    source = "/n 1 1 add def 10 20 n copy moveto lineto"
    body = Eikogram::Ps.parse(source).body

    expect(body.last(2)).to all(have_attributes(x: 10.0, y: 20.0))
  end

  it "reuses a literal procedure without charging discarded operands" do
    calls = "box rectfill\n" * 40_000
    source = "%!PS\n/box { 0 0 10 10 } def\n#{calls}"
    body = Eikogram::Ps.parse(source).body

    expect(body.size).to eq(80_003)
    expect(body.grep(Eikogram::Ps::Model::InvokeProcedure).size).to eq(40_000)
    expect(body.last).to have_attributes(width: 10.0, height: 10.0)
  end

  it "still bounds procedure operands that remain on the live stack" do
    source = "/batch { #{'1 ' * 1024} } def #{'batch ' * 70}"

    expect { Eikogram::Ps.parse(source) }
      .to raise_error(Eikogram::Ps::SizeLimitError, /operand/)
  end

  it "does not accumulate operands from calls to a color procedure" do
    definitions = "/K { setcmykcolor } def /f { fill } def " \
                  "/black { 0 0 0 1 K } def\n"
    source = definitions + ("black f\n" * 25_000)
    builder = described_class.new(Eikogram::Ps::Source.tokenize(source))
    body = builder.build.body

    expect(body.size).to eq(50_009)
    expect(body.grep(Eikogram::Ps::Model::InvokeProcedure).size).to eq(50_000)
    expect(builder.stack).to be_empty
  end

  ["{ pop } if", "{ pop } { } ifelse"].each do |guard|
    it "preserves the string below a successful where and #{guard}" do
      body = Eikogram::Ps.parse("(Hello) /moveto where #{guard} show").body

      expect(body.last.text).to equal(body.first)
      expect(body.last.text.value).to eq("Hello")
    end
  end

  it "preserves both moveto coordinates across a where guard" do
    body = Eikogram::Ps.parse("10 /moveto where { pop } if 20 moveto").body

    expect(body.last).to have_attributes(x: 10.0, y: 20.0)
  end

  it "preserves the key and value below a where guard" do
    body = Eikogram::Ps.parse("/k 5 /moveto where { pop } if def").body

    expect(body.last).to have_attributes(key: body.first, value: body[1])
  end

  it "skips the true branch on a failed lookup" do
    body = Eikogram::Ps.parse("(Hello) /missing where { pop } if show").body

    expect(body.last.text).to equal(body.first)
  end

  it "keeps an existing dictionary when the where guard succeeds" do
    source = "/d 10 dict def d begin /p { stop } def end " \
             "/d where { pop } { /d 10 dict def } ifelse d begin p end"
    body = Eikogram::Ps.parse(source).body

    expect(body[-2].procedure).to equal(body[7])
  end

  it "restores the outer binding after a procedure opens a dictionary" do
    source = "/p { stop } def /d 10 dict def /start { d begin } def " \
             "start /p { pop } def end start p end p"
    body = Eikogram::Ps.parse(source).body

    expect(body[-3].procedure.body.first.keyword).to eq("pop")
    expect(body.last.procedure).to equal(body[1])
  end

  it "leaves both branches alone when the condition is unresolved" do
    source = "(Hello) rand 5 gt { pop } { pop } ifelse show"
    body = Eikogram::Ps.parse(source).body

    expect(body.last.text).to equal(body.first)
  end
end
