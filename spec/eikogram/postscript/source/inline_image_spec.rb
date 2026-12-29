# frozen_string_literal: true

require "spec_helper"
require "timeout"

RSpec.describe Eikogram::Postscript::Source::InlineImage do
  let(:ps) { Eikogram::Postscript }
  let(:named_image) do
    "w 2 8 [3 0 0 2 0 0] {currentfile s readhexstring pop} image"
  end
  let(:hex_image) do
    "/s 3 string def 3 2 8 [3 0 0 2 0 0] " \
      "{currentfile s readhexstring pop} image"
  end

  literal_sources = {
    "readstring" => "currentfile 2 string readstring(ab)pop",
    "image" => "1 1 8 [1 0 0 -1 0 1] currentfile image(a)pop",
    "imagemask" => "1 1 true [1 0 0 -1 0 1] currentfile imagemask(a)pop",
    "colorimage" => "1 1 8 [1 0 0 -1 0 1] currentfile false 3 " \
                    "colorimage(abc)pop",
  }
  suffixes = ["<6162>", "/name", "[1]", "{1}", "<< /x 1 >>", "% comment\n",
              "%%Marker\n"]

  hex_rows = %w[5e9999 5E9999]
  reader_proc = "{currentfile s readhexstring pop}"
  image_args = "2 8 [3 0 0 2 0 0] #{reader_proc} image"
  bindings = {
    "a local dictionary" => "/w 3 def 1 dict begin /w 300 def end",
    "store" => "/w 300 def /w 3 store",
    "a setter procedure" => "/w 300 def /setw { /w 3 def } def setw",
    "a loaded setter" => "/a { /w 3 def } def /b /a load def /w 300 def b",
    "a setter argument" => "/w 300 def /setw { /w exch def } def 3 setw",
    "a taken if" => "/w 300 def true { /w 3 def } if",
    "a skipped if" => "/w 3 def false { /w 300 def } if",
    "the first ifelse branch" =>
      "/w 300 def true { /w 3 store } { /w 400 def } ifelse",
    "the second ifelse branch" =>
      "/w 300 def false { /w 400 def } { /w 3 def } ifelse",
    "a redefined false" => "/false true def /w 300 def false { /w 3 def } if",
    "a redefined true" =>
      "/true false def true { /w 300 def } { /w 3 def } ifelse",
    "a restored boolean" =>
      "/true false def save /true 1 def restore /w 3 def true {/w 300 def} if",
    "addition" => "/w 300 def /w 1 2 add def",
    "subtraction" => "/w 300 def /w 10 7 sub def",
    "integer division" => "/w 300 def /w 6 2 idiv def",
    "a userdict write" => "/w 300 def userdict /w 3 put",
    "restore" => "/w 3 def save /w 300 def restore",
  }
  unresolved_writes = [
    "3 /w 1 index def pop",
    "/v 3 def /w /v load def",
    "/w 9 sqrt cvi def",
    "/w 9 sqrt cvi store",
    "1 1 eq { /w 3 def } if",
    "1 2 eq {} { /w 3 def } ifelse",
    "/true 1 2 eq def /w 3 def true { /w 300 def } if",
    "/false true def /x 9 sqrt cvi def /w 300 def false { /w 3 def } if",
    "true { /w 1 2 add def } if",
    "/setw { /w 3 def } def true /setw load if",
    "/setw { /w 9 sqrt cvi def } def setw",
    "userdict /w 9 sqrt cvi put",
    "/d << /w 3 >> def d begin",
  ]
  executed_writes = [
    "{ /w 3 def } exec",
    "1 { /w 3 def } repeat",
    "3 1 3 { /w exch def } for",
    "[3] { /w exch def } forall",
    "{ /w 3 def exit } loop",
    "{ /w 3 def } stopped pop",
  ]
  hex_sources = {
    "an image procedure" => "/go { 3 #{image_args} } def go",
    "a procedure that restores graphics state after image" =>
      "/go { gsave 3 #{image_args} grestore } def go",
    "a named dictionary width" =>
      "/w 3 def << /ImageType 1 /Width w /Height 2 /BitsPerComponent 8 " \
      "/Decode [0 1] /ImageMatrix [3 0 0 2 0 0] " \
      "/DataSource #{reader_proc} >> image",
    "a named current file" =>
      "/f currentfile def 3 2 8 [3 0 0 2 0 0] {f s readhexstring pop} image",
    "a wrapped reader" => "/r #{reader_proc} def 3 2 8 [3 0 0 2 0 0] {r} image",
    "an exchanged width" => "3 /w exch def w #{image_args}",
    "a product" => "1 3 mul #{image_args}",
    "a difference" => "4 1 sub #{image_args}",
    "a named width" => "/w 3 def w 2 8 [3 0 0 2 0 0] #{reader_proc} image",
    "a computed width" => "/w 9 sqrt cvi def w #{image_args}",
    "an inline width expression" => "6 2 div cvi #{image_args}",
    "a read-only conditional" => "/w 3 def 1 1 eq { 0 pop } if w #{image_args}",
    "a computed height" => "3 1 1 add 8 [3 0 0 2 0 0] #{reader_proc} image",
    "a loaded reader" => "/r #{reader_proc} def 3 2 8 [3 0 0 2 0 0] " \
                         "/r load image",
    "separate color readers" => "1 2 8 [3 0 0 2 0 0] " \
                                "#{reader_proc} #{reader_proc} " \
                                "#{reader_proc} true 3 colorimage",
  }

  it "tokenizes thousands of images sharing one width in bounded time" do
    image = "w 2 8 [3 0 0 2 0 0] {currentfile 3 string readhexstring pop} " \
            "image\n00ff00\n00ff00\n"
    tokens = Timeout.timeout(10) { ps.tokenize("/w 3 def #{image * 2000}") }
    expect(tokens.count { |token| token.type == :inline_data }).to eq(2000)
  end

  %i[ruby native].each do |engine|
    context "with the #{engine} lexer" do
      before do
        skip "parsanol native engine unavailable" if engine == :native &&
          !Eikogram::Postscript::Source::NativeEngine.available?
      end

      literal_sources.each do |reader, source|
        it "round-trips a string immediately after #{reader} as a literal" do
          program = ps.parse(source, engine: engine)
          literal = program.body[-2]
          expect(literal).to be_a(ps::Model::Literals::StringLiteral)
          output = ps.serialize(program)
          reparsed = ps.parse(output, engine: engine)
          expect(reparsed.body[-3]).to eq(literal)
          expect(reparsed.body[-2].keyword).to eq("pop")
          expect(reparsed.body.grep(ps::Model::Program::InlineData)).to be_empty
          expect(ps.serialize(reparsed)).to eq(output)
        end
      end

      suffixes.each do |suffix|
        it "keeps #{suffix.inspect} after readstring out of inline data" do
          source = "currentfile 2 string readstring#{suffix} pop showpage"
          program = ps.parse(source, engine: engine)
          output = ps.serialize(program)
          reparsed = ps.parse(output, engine: engine)
          expect(reparsed.body.map(&:class)).to eq(program.body.map(&:class))
          expect(reparsed.body[-2].keyword).to eq("pop")
          expect(ps.serialize(reparsed)).to eq(output)
        end
      end

      it "keeps the added showpage out of a reader at EOF" do
        program = ps.parse("currentfile 2 string readstring", engine: engine)
        output = ps.serialize(program)
        reparsed = ps.parse(output, engine: engine)
        expect(reparsed.body.last.keyword).to eq("showpage")
        expect(ps.serialize(reparsed)).to eq(output)
      end

      it "allows a copied program to supply the reader's payload" do
        program = ps.parse("currentfile 2 string readstring", engine: engine)
        data = ps::Model::Program::InlineData.new("()")
        output = ps.serialize(program.append(data))
        expect(ps.parse(output, engine: engine).body[-2].bytes).to eq("()")
      end

      it "keeps normal line breaks for an image with a literal source" do
        source = "currentfile pop 1 1 8 [1 0 0 -1 0 1] (x) image(a)pop"
        output = ps.serialize(ps.parse(source, engine: engine))
        expect(output).to include("image\n(a)\npop\n")
      end

      {
        "a binary payload starting with a string delimiter" =>
          ["currentfile 4 string readstring", "(ab)"],
        "hex rows with whitespace between digits" =>
          ["2 2 8 [2 0 0 2 0 0] {currentfile 2 string readhexstring pop} image",
           "0 aFF\n5E99"],
        "hex rows with non-hex separators" =>
          ["/s 3 string def 3 2 8 [3 0 0 2 0 0] " \
           "{currentfile s readhexstring pop} image",
           "00:ff:00\n5e9999"],
        "a raw row procedure" =>
          ["4 2 8 [4 0 0 -2 0 2] {currentfile 4 string readstring pop} image",
           "\x00}\n%\xFF(> ".b],
        "a bound binary row procedure" =>
          ["1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile 1 string readstring pop} bind image", "}"],
        "a bound colorimage procedure with a named buffer" =>
          ["/row 3 string def 1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile row readstring pop} bind false 3 colorimage", "}%>"],
        "an ASCII85 procedure that reads the filtered file" =>
          ["1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile /ASCII85Decode filter 1 string readstring pop} image",
           "!!~>"],
        "an ASCII85 reader that tests the readstring flag" =>
          ["1 1 8 [1 0 0 -1 0 1] {currentfile /ASCII85Decode filter " \
           "1 string readstring {} if} image", "!!~>"],
        "a binary reader that branches on the readstring flag" =>
          ["/row 1 string def 1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile row readstring {} {} ifelse} bind image", "}"],
        "a bound ASCII85 procedure that reads into a named buffer" =>
          ["/row 1 string def 1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile /ASCII85Decode filter row readstring pop} bind image",
           "!!~>"],
        "binary RGB bytes that spell an operator" =>
          ["1 1 8 [1 0 0 -1 0 1] currentfile false 3 colorimage", "add"],
        "an ASCII85 RGB stream" =>
          ["1 1 8 [1 0 0 -1 0 1] currentfile /ASCII85Decode filter " \
           "false 3 colorimage", "!!!!~>"],
        "byte-padded mask rows" =>
          ["9 2 true [9 0 0 -2 0 2] currentfile imagemask", "}}}}"],
        "a raw image dictionary" =>
          ["<< /ImageType 1 /Width 1 /Height 1 /BitsPerComponent 8 " \
           "/ImageMatrix [1 0 0 -1 0 1] /Decode [0 1 0 1 0 1] " \
           "/DataSource currentfile >> image", "%%}"],
        "an ASCII85 image dictionary" =>
          ["<< /ImageType 1 /Width 4 /Height 1 /BitsPerComponent 8 " \
           "/ImageMatrix [4 0 0 -1 0 1] /Decode [0 1] " \
           "/DataSource currentfile /ASCII85Decode filter >> image",
           "!!%\n>(~>"],
        "an explicit byte count" =>
          ["currentfile 4 string readstring", "\n}\x80%".b],
      }.each do |name, (reader, bytes)|
        it "preserves #{name} and resumes immediately after the payload" do
          source = "#{reader}\r\n#{bytes}showpage"
          tokens = ps.tokenize(source, engine: engine)
          expect(tokens[-2]).to have_attributes(type: :inline_data,
                                                position: [2, 1], value: bytes)
          expect(tokens[-2].value.encoding).to eq(Encoding::BINARY)
          program = ps.parse(source, engine: engine)
          expect(program.body[-2].bytes).to eq(bytes)
          expect(program.body.last.keyword).to eq("showpage")
          output = ps.serialize(program)
          expect(output).to include("\n#{bytes}\n")
          expect(ps.parse(output, engine: engine).body[-2].bytes).to eq(bytes)
        end
      end

      it "counts CR-only lines inside hex image data" do
        source = "#{hex_image}\r00ff00\r00ff00\rshowpage\r"
        expect(ps.tokenize(source, engine: engine).last)
          .to have_attributes(value: "showpage", position: [4, 1])
      end

      hex_sources.each do |description, operands|
        it "preserves numeric-looking hex rows with #{description}" do
          source = "/s 3 string def #{operands}\n00ff00\n5e9999\nshowpage"
          program = ps.parse(source, engine: engine)
          expect(program.body[-2].bytes).to eq("00ff00\n5e9999")
          expect(program.body.last.keyword).to eq("showpage")
          reparsed = ps.parse(ps.serialize(program), engine: engine)
          expect(reparsed.body[-2].bytes).to eq("00ff00\n5e9999")
        end
      end

      it "ignores an image in a nested procedure that is discarded" do
        source = "/go { { #{hex_image} } pop } def go\n0 0 moveto showpage"
        body = ps.parse(source, engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(body.last.keyword).to eq("showpage")
      end

      it "stops treating a reassigned file name as currentfile" do
        source = "/f currentfile def /f (00ff00>) /ASCIIHexDecode filter def " \
                 "3 1 8 [3 0 0 1 0 0] {f 3 string readhexstring pop} image\n" \
                 "0 0 moveto showpage"
        body = ps.parse(source, engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(body.last.keyword).to eq("showpage")
      end

      bindings.each do |context, setup|
        it "keeps drawing commands after a width changed by #{context}" do
          source = "#{setup} /s 3 string def #{named_image}\n00ff00\n00ff00\n" \
                   "0 0 moveto 10 10 lineto stroke\nshowpage\n"
          body = ps.parse(source, engine: engine).body
          expect(body.grep(ps::Model::Program::InlineData).map(&:bytes))
            .to eq(["00ff00\n00ff00"])
          expect(body.grep(ps::Model::Operator).last(4).map(&:keyword))
            .to eq(%w[moveto lineto stroke showpage])
        end
      end

      it "applies a setter defined by bind def between two images" do
        source = "/s 3 string def /bdef { bind def } bind def " \
                 "/size { /w exch def } bdef /w 6 def " \
                 "w 1 8 [3 0 0 2 0 0] {currentfile s readhexstring pop} " \
                 "image\n00ff0000ff00\n3 size #{named_image}\n" \
                 "00ff00\n00ff00\n" \
                 "0 0 moveto 10 10 lineto stroke\nshowpage\n"
        body = ps.parse(source, engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq(["00ff0000ff00", "00ff00\n00ff00"])
        expect(body.grep(ps::Model::Operator).last(4).map(&:keyword))
          .to eq(%w[moveto lineto stroke showpage])
      end

      it "uses the width in a dictionary literal only until end" do
        source = "/s 3 string def /w 1 def << /w 3 >> begin #{named_image}\n" \
                 "00ff00\n00ff00\nend #{named_image}\nffff\nshowpage"
        body = ps.parse(source, engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq(["00ff00\n00ff00", "ffff"])
        expect(body.grep(ps::Model::Operator).map(&:keyword))
          .to include("end", "showpage")
      end

      unresolved_writes.each do |write|
        it "discards the old width after an unresolved write with #{write}" do
          source = "/w 300 def #{write} /s 3 string def #{named_image}\n" \
                   "00ff00\n00ff00\n0 0 moveto 10 10 lineto stroke\nshowpage\n"
          body = ps.parse(source, engine: engine).body
          expect(body.grep(ps::Model::Operator).last(4).map(&:keyword))
            .to eq(%w[moveto lineto stroke showpage])
        end
      end

      executed_writes.each do |write|
        it "keeps drawing commands after a width set by #{write}" do
          source = "/w 300 def /s 3 string def #{write} #{named_image}\n" \
                   "00ff00\n00ff00\n0 0 moveto 10 10 lineto stroke\nshowpage\n"
          body = ps.parse(source, engine: engine).body
          expect(body.grep(ps::Model::Operator).last(4).map(&:keyword))
            .to eq(%w[moveto lineto stroke showpage])
          expect(body.grep(ps::Model::Program::InlineData).map(&:bytes))
            .to eq(["00ff00\n00ff00"])
        end
      end

      it "keeps code out of an incomplete set of unknown-width hex rows" do
        source = "/s 3 string def /w 9 sqrt cvi def #{named_image}\n" \
                 "00ff00\n0 0 moveto 10 10 lineto stroke\nshowpage\n"
        body = ps.parse(source, engine: engine).body
        expect(body.grep(ps::Model::Operator).last(4).map(&:keyword))
          .to eq(%w[moveto lineto stroke showpage])
        expect(body.grep(ps::Model::Program::InlineData)).to be_empty
      end

      it "requires equal row lengths before inferring an unknown width" do
        source = "/s 3 string def /w 9 sqrt cvi def #{named_image}\n" \
                 "00ff00\n1234\npop showpage"
        body = ps.parse(source, engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(body[-3].value).to eq(1234)
      end

      it "round-trips only the declared number of unknown-width hex rows" do
        rows = "00ff00\r\n5E9999"
        source = "/s 3 string def /w 9 sqrt cvi def #{named_image}\r\n" \
                 "#{rows}\r\n123456\npop showpage"
        program = ps.parse(source, engine: engine)
        reparsed = ps.parse(ps.serialize(program), engine: engine)
        expect(reparsed.body[-4].bytes).to eq(rows)
        expect(reparsed.body[-3].value).to eq(123456)
      end

      it "keeps drawing commands after a binary image with a redefined width" do
        source = "/w 300 def /w 1 2 add def /s 3 string def w 2 8 " \
                 "[3 0 0 2 0 0] {currentfile s readstring pop} image\n" \
                 "abcdef\n0 0 moveto 10 10 lineto stroke\nshowpage\n"
        body = ps.parse(source, engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq(["abcdef"])
        expect(body.grep(ps::Model::Operator).last(4).map(&:keyword))
          .to eq(%w[moveto lineto stroke showpage])
      end

      it "accepts a short hex image at EOF" do
        program = ps.parse("#{hex_image}\n00ff00\n", engine: engine)
        expect(program.body.last.bytes).to eq("00ff00\n")
      end

      it "keeps the added showpage after a short hex image" do
        program = ps.parse("#{hex_image}\n00ff00\n", engine: engine)
        reparsed = ps.parse(ps.serialize(program), engine: engine)
        expect(reparsed.body.last.keyword).to eq("showpage")
        expect(reparsed.body[-2].bytes).to eq("00ff00\n")
      end

      it "preserves a literal delimiter after an image with a named width" do
        source = "/w 3 def /s 3 string def w 2 8 [3 0 0 2 0 0] " \
                 "{currentfile s readhexstring pop} image(ab)pop"
        output = ps.serialize(ps.parse(source, engine: engine))
        body = ps.parse(output, engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(body[-2].keyword).to eq("pop")
      end

      it "counts hex digits in a page trailer embedded in a complete row" do
        bytes = "00ff00\nshowpage\n%%EOF\n12"
        source = "#{hex_image}\n#{bytes}\nshowpage\n"
        body = ps.parse(source, engine: engine).body
        expect(body[-2].bytes).to eq(bytes)
        expect(body.last.keyword).to eq("showpage")
      end

      hex_rows.each do |row|
        it "keeps #{row} as hex image data through serialization" do
          source = "#{hex_image}\n00ff00\n#{row}\n"
          program = ps.parse(source, engine: engine)
          expect(program.body.last).to be_a(ps::Model::Program::InlineData)
          expect(program.body.last.bytes).to eq("00ff00\n#{row}")
          reparsed = ps.parse(ps.serialize(program), engine: engine)
          expect(reparsed.body[-2].bytes).to eq(program.body.last.bytes)
        end
      end

      it "ignores DSC between operands but retains the comments in order" do
        source = "1 %%Width\n1 8 [1 0 0 -1 0 1] {%%Row\n" \
                 "currentfile 1 string readstring %%Read\npop} %%Source\n" \
                 "image\n}\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.dsc_comments.map(&:text))
          .to eq(["%%Width", "%%Row", "%%Read", "%%Source"])
        expect(program.body[-2].bytes).to eq("}")
        expect(program.body.last.keyword).to eq("showpage")
      end

      it "ignores DSC within a dictionary's ASCII85 filter expression" do
        source = "<< /ImageType 1 /Width 1 /Height 1 /BitsPerComponent 8 " \
                 "/ImageMatrix [1 0 0 -1 0 1] /Decode [0 1] " \
                 "/DataSource %%Source\ncurrentfile %%File\n" \
                 "/ASCII85Decode %%Decode\nfilter >> %%Reader\n" \
                 "image\n!!~>showpage"
        tokens = ps.tokenize(source, engine: engine)
        expect(tokens[-2]).to have_attributes(type: :inline_data,
                                              position: [6, 1], value: "!!~>")
        program = ps.parse(source, engine: engine)
        expect(program.body[-2].bytes).to eq("!!~>")
        expect(program.dsc_comments.size).to eq(4)
      end

      it "does not require data when a procedure discards its filter" do
        source = "1 1 8 [1 0 0 -1 0 1] " \
                 "{currentfile /ASCII85Decode filter pop (x)} image\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.last.keyword).to eq("showpage")
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
      end

      it "keeps code before a later ~> when the filter was never read" do
        source = "1 1 8 [1 0 0 -1 0 1] " \
                 "{currentfile /ASCII85Decode filter pop (x)} image\n" \
                 "showpage % ~>\n"
        tokens = ps.tokenize(source, engine: engine)
        expect(tokens.last).to have_attributes(type: :operator,
                                               value: "showpage")
      end

      it "does not mistake a read from another file for an ASCII85 read" do
        source = "/other (78>) /ASCIIHexDecode filter def " \
                 "1 1 8 [1 0 0 -1 0 1] {currentfile /ASCII85Decode filter " \
                 "pop other 1 string readstring pop} image\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.last.keyword).to eq("showpage")
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
      end

      it "reports a stray brace after a bound reader discards currentfile" do
        source = "/other (78>) /ASCIIHexDecode filter def " \
                 "1 1 8 [1 0 0 -1 0 1] {currentfile pop other 1 string " \
                 "readstring pop} bind image\n}"
        expect(ps.tokenize(source, engine: engine).last.type).to eq(:proc_close)
        expect { ps.parse(source, engine: engine) }
          .to raise_error(ps::SyntaxError) { |error|
            expect(error.source_position).to eq([2, 1])
          }
      end

      it "keeps code after a read from a file already on the stack" do
        source = "(78>) /ASCIIHexDecode filter 1 string " \
                 "1 1 8 [1 0 0 -1 0 1] {currentfile pop readstring pop} " \
                 "bind image\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.last.keyword).to eq("showpage")
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
      end

      it "counts embedded line feeds and byte columns after binary data" do
        source = "(é) 4 1 8 [4 0 0 -1 0 1] currentfile image\n".b +
          "\xFF\n\xC3\xA9showpage".b
        tokens = ps.tokenize(source, engine: engine)
        expect(tokens.last(2).map(&:position)).to eq([[2, 1], [3, 3]])
      end

      it "positions a stray brace immediately after a second payload" do
        source = "1 1 8 [1 0 0 -1 0 1] currentfile image\n}\n" \
                 "1 1 8 [1 0 0 -1 0 1] currentfile /ASCII85Decode filter " \
                 "image\n!!~>}"
        expect { ps.parse(source, engine: engine) }
          .to raise_error(Eikogram::Postscript::SyntaxError) { |error|
            expect(error.source_position).to eq([4, 5])
          }
      end

      it "keeps ASCII85 syntax out of grammar diagnostics" do
        source = "1 1 8 [1 0 0 -1 0 1] currentfile /ASCII85Decode filter " \
                 "image\n!!~>\nshowpage"
        grammar = Eikogram::Postscript::Validation::Grammar
        expect(grammar.check(source, engine: engine)).to be_empty
      end

      it "rejects truncated binary and unterminated ASCII85 data" do
        prefix = "4 1 8 [4 0 0 -1 0 1] currentfile "
        tails = ["image\nabc", "/ASCII85Decode filter image\n!!!!!"]
        tails.each do |tail|
          expect { ps.parse(prefix + tail, engine: engine) }
            .to raise_error(Eikogram::Postscript::LexError)
        end
      end

      it "leaves comments, strings and unexecuted procedures alone" do
        source = "% currentfile image\n(currentfile /ASCII85Decode filter) " \
                 "{ 1 1 8 [1 0 0 -1 0 1] currentfile image }\n} "
        expect { ps.parse(source, engine: engine) }
          .to raise_error(Eikogram::Postscript::SyntaxError) { |error|
            expect(error.source_position).to eq([3, 1])
          }
      end

      it "does not treat an unrelated currentfile as an image source" do
        source = "currentfile pop 1 1 8 [1 0 0 -1 0 1] (x) image\n}"
        expect { ps.parse(source, engine: engine) }
          .to raise_error(Eikogram::Postscript::SyntaxError)
      end
    end
  end
end
