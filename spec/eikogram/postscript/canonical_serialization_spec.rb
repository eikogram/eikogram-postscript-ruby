# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"

# Byte-level checks for the rules in docs/canonical-serialization.adoc
# marked Implemented. Target and OPEN rules are deliberately not asserted.
# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "postscript canonical serialization" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:fixture_paths) do
    Dir[File.join(root, "spec/fixtures/**/*.{ps,eps}")].sort
  end

  def serialize(source, **opts)
    Postscript.serialize(Postscript.parse(source), creator: "Test", **opts)
  end

  describe "number formatting" do
    {
      0 => "0", -0.0 => "0", 10 => "10", 10.0 => "10", 1.5 => "1.5",
      -2.25 => "-2.25", 0.1 => "0.1", 0.12345 => "0.1235", 100.5 => "100.5"
    }.each do |input, bytes|
      it "formats #{input.inspect} as #{bytes}" do
        expect(Postscript::FormatNumber.call(input)).to eq(bytes)
      end
    end

    it "rejects non-finite numbers" do
      expect { Postscript::FormatNumber.call(Float::NAN) }
        .to raise_error(ArgumentError)
    end
  end

  describe "string escaping" do
    let(:serializer) do
      Postscript::Serializer.new(Postscript::Model::Program.new,
                                 eps: false, creator: "Test")
    end

    {
      "plain" => "(plain)",
      "a(b)c" => "(a\\(b\\)c)",
      "back\\slash" => "(back\\\\slash)",
      "l1\nl2\r\tend" => "(l1\\nl2\\r\\tend)",
    }.each do |input, bytes|
      it "escapes #{input.inspect}" do
        expect(serializer.escape_string(input)).to eq(bytes)
      end
    end
  end

  describe "golden bytes" do
    it "writes the header, body and trailer for a minimal EPS" do
      source = <<~PS
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 200 150
        %%Title: Demo
        showpage
      PS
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

    it "omits the EPSF marker, optional comments and appends showpage" do
      expect(serialize("%!PS-Adobe-3.0\n")).to eq(
        "%!PS-Adobe-3.0\n" \
        "%%Creator: Test\n" \
        "%%LanguageLevel: 3\n" \
        "%%EndComments\n" \
        "showpage\n" \
        "%%EOF\n",
      )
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
      expect(fixture_paths).not_to be_empty
    end

    Dir[File.expand_path("../fixtures/**/*.{ps,eps}", __dir__)].sort
      .each do |path|
      name = path.sub(%r{.*/spec/fixtures/}, "")

      it "serialize(parse(serialize(p))) == serialize(p) for #{name}" do
        program = begin
          Postscript.parse(File.read(path))
        rescue Postscript::Error
          skip "#{name} does not parse"
        end
        once = Postscript.serialize(program, creator: "Test")
        # "Unknown operators" is a Target rule: the comment line it
        # writes does not re-parse, so it is left out of this check.
        if once.match?(/^% unhandled operator: /)
          skip "#{name} has unknown operators (Target rule)"
        end

        twice = Postscript.serialize(Postscript.parse(once), creator: "Test")
        expect(twice).to eq(once)
      end
    end
  end

  describe "locale independence" do
    let(:script) do
      <<~RUBY
        require "postscript"
        src = "%!PS-Adobe-3.0\\n%%BoundingBox: 0 0 100.5 100\\n" \\
              "1.23456 0.5 moveto (a(b)) show\\n"
        $stdout.binmode
        print Postscript.serialize(Postscript.parse(src), creator: "Test")
      RUBY
    end

    def run_under(locale)
      out, err, status = Open3.capture3(
        { "LC_ALL" => locale, "LANG" => locale },
        RbConfig.ruby, "-I", File.join(root, "lib"), "-e", script
      )
      raise "subprocess failed under #{locale}: #{err}" unless status.success?

      out
    end

    it "is byte-identical under LC_ALL=de_DE.UTF-8 and LC_ALL=C" do
      german = run_under("de_DE.UTF-8")
      expect(german).to include("1.2346")
      expect(german).to eq(run_under("C"))
    end
  end
end
