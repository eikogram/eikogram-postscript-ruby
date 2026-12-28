# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "tmpdir"

# Byte-level checks for the rules in docs/canonical-serialization.adoc
# marked Implemented. Target and OPEN rules are deliberately not asserted.
# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "PostScript canonical serialization" do
  root = File.expand_path("../../..", __dir__)
  fixture_glob = File.join(root, "spec/fixtures/**/*.{ps,eps}")

  def serialize(source, **opts)
    Eikogram::Postscript.serialize(Eikogram::Postscript.parse(source),
                                   creator: "Test", **opts)
  end

  describe "number formatting" do
    {
      0 => "0", -0.0 => "0", 10 => "10", 10.0 => "10", 1.5 => "1.5",
      -2.25 => "-2.25", 0.1 => "0.1", 0.123456 => "0.1235", 100.5 => "100.5",
      -0.00001 => "0", -0.00004 => "0", -0.0001 => "-0.0001"
    }.each do |input, bytes|
      it "formats #{input.inspect} as #{bytes}" do
        expect(Eikogram::Postscript::FormatNumber.call(input)).to eq(bytes)
      end
    end

    [Float::NAN, Float::INFINITY, -Float::INFINITY].each do |value|
      it "rejects #{value.inspect}" do
        expect { Eikogram::Postscript::FormatNumber.call(value) }
          .to raise_error(ArgumentError)
      end
    end
  end

  describe "string escaping" do
    let(:serializer) do
      Eikogram::Postscript::Serializer.new(
        Eikogram::Postscript::Model::Program.new, eps: false, creator: "Test"
      )
    end

    {
      "plain" => "(plain)",
      "a(b)c" => "(a\\(b\\)c)",
      "back\\slash" => "(back\\\\slash)",
      "l1\nl2\r\tend" => "(l1\\nl2\\r\\tend)",
      "caf\xE9".b => "(caf\\351)",
      "\x00\x7F" => "(\\000\\177)",
    }.each do |input, bytes|
      it "escapes #{input.inspect}" do
        expect(serializer.escape_string(input)).to eq(bytes)
      end
    end
  end

  describe "golden bytes" do
    it "writes the header, body and trailer for a minimal EPS" do
      source = "%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 200 150\n" \
               "%%Title: Demo\nshowpage\n"
      expect(serialize(source, eps: true)).to eq(
        "%!PS-Adobe-3.0 EPSF-3.0\n" \
        "%%Creator: Test\n" \
        "%%BoundingBox: 0 0 200 150\n" \
        "%%Title: Demo\n" \
        "%%LanguageLevel: 3\n" \
        "%%EndComments\n" \
        "showpage\n" \
        "%%EOF\n",
      )
    end

    it "omits the EPSF marker and absent comments, and appends showpage" do
      expect(serialize("%!PS-Adobe-3.0\n")).to eq(
        "%!PS-Adobe-3.0\n" \
        "%%Creator: Test\n" \
        "%%LanguageLevel: 3\n" \
        "%%EndComments\n" \
        "showpage\n" \
        "%%EOF\n",
      )
    end

    it "uses the gem name, without a version, as the default creator" do
      out = Eikogram::Postscript.serialize(Eikogram::Postscript.parse(""))
      expect(out.lines[1]).to eq("%%Creator: Eikogram::Postscript\n")
    end

    it "is byte-identical whatever VERSION is" do
      program = Eikogram::Postscript.parse("1 2 moveto\n")
      before = Eikogram::Postscript.serialize(program)
      stub_const("Eikogram::Postscript::VERSION", "9.9.9")
      expect(Eikogram::Postscript.serialize(program)).to eq(before)
    end

    it "keeps an unknown operator at statement level and inline" do
      out = serialize("1 2 foo\n[ 1 bar ] pop\n")
      expect(out).to include("\n1\n2\nfoo\n")
      expect(out).to include("[ 1 bar ]\n")
      expect(out).not_to include("unhandled")
    end

    it "writes byte 0xE9 as an octal escape and re-parses to the same bytes" do
      source = "(caf\xE9) pop\n".b
      out = serialize(source)
      expect(out).to include("(caf\\351)\n")
      expect(Eikogram::Postscript.parse(out).body.first.value.b)
        .to eq("caf\xE9".b)
    end

    it "writes a multi-line title as DSC continuation lines" do
      header = Eikogram::Postscript::Model::Program::Header.new(title: "A\nB")
      program = Eikogram::Postscript::Model::Program.new(header: header)
      # A line break inside a DSC comment value becomes a `%%+` continuation
      # line (DSC convention) so no raw CR or LF can end the comment early;
      # the parser joins continuation lines back into the value.
      expect(Eikogram::Postscript.serialize(program, creator: "Test"))
        .to include("%%Title: A\n%%+ B\n")
    end

    it "does not duplicate an existing showpage" do
      expect(serialize("showpage\n").scan("showpage").size).to eq(1)
    end

    it "writes HiResBoundingBox with FormatNumber formatting" do
      source = "%!PS-Adobe-3.0\n%%HiResBoundingBox: 0.0 0.0 99.5 49.5\n"
      expect(serialize(source))
        .to include("%%HiResBoundingBox: 0 0 99.5 49.5\n")
    end

    it "writes operands and operators one statement per line" do
      out = serialize("10 20.50 moveto 90 -0 lineto stroke\n")
      expect(out).to include("\n10\n20.5\nmoveto\n90\n0\nlineto\nstroke\n")
    end

    it "keeps dictionary keys in source order" do
      out = serialize("<< /b 1 /a 2 /c 3 >> pop\n")
      expect(out).to include("<<\n/b 1\n/a 2\n/c 3\n>>\npop\n")
    end
  end

  describe "idempotence over spec/fixtures" do
    it "finds fixtures" do
      expect(Dir[File.join(__dir__, "../../fixtures/**/*.{ps,eps}")])
        .not_to be_empty
    end

    Dir[fixture_glob].each do |path|
      name = path.delete_prefix("#{root}/spec/fixtures/")

      it "serialize(parse(serialize(p))) == serialize(p) for #{name}" do
        program = begin
          Eikogram::Postscript.parse(File.binread(path))
        rescue Eikogram::Postscript::Error
          skip "#{name} does not parse"
        end
        once = Eikogram::Postscript.serialize(program, creator: "Test")
        twice = serialize(once)
        expect(twice).to eq(once)
      end
    end
  end

  describe "idempotence for negatives that round to zero" do
    [
      "-0.00001 pop\n",
      "-0.00004 0 moveto\n",
      "[ -0.00002 ] pop\n",
      "%!PS-Adobe-3.0\n%%HiResBoundingBox: -0.00001 0 1 1\n",
    ].each do |source|
      it "prints 0, not -0, and is idempotent for #{source.inspect}" do
        once = serialize(source)
        expect(once).not_to match(/(?<![\w.])-0(?![\d.])/)
        expect(serialize(once)).to eq(once)
      end
    end
  end

  describe "locale independence" do
    script = <<~RUBY
      require "eikogram/postscript"
      src = "%!PS-Adobe-3.0\\n%%BoundingBox: 0 0 100.5 100\\n" \\
            "1.23456 0.5 moveto (a(b)) show\\n"
      $stdout.binmode
      print Eikogram::Postscript.serialize(
        Eikogram::Postscript.parse(src), creator: "Test"
      )
    RUBY

    # The script runs from a file, not `-e`: Windows rebuilds the command
    # line from argv, and its quoting mangles the script's `\"` and newlines.
    define_method(:run_under) do |locale|
      Dir.mktmpdir do |dir|
        path = File.join(dir, "serialize.rb")
        File.binwrite(path, script)
        out, err, status = Open3.capture3(
          { "LC_ALL" => locale, "LANG" => locale },
          RbConfig.ruby, "-I", File.join(root, "lib"), path,
          binmode: true
        )
        raise "subprocess failed under #{locale}: #{err}" unless status.success?

        out
      end
    end

    it "is byte-identical under LC_ALL=de_DE.UTF-8 and LC_ALL=C" do
      german = run_under("de_DE.UTF-8")
      expect(german).to include("\n1.2346\n0.5\nmoveto\n(a\\(b\\))\nshow\n")
      expect(german).to eq(run_under("C"))
    end
  end
end
