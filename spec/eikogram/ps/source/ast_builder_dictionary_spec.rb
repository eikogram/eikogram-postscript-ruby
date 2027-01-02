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
