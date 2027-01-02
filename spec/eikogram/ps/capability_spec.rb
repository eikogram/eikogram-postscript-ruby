# frozen_string_literal: true

require "fileutils"
require "spec_helper"

RSpec.describe Eikogram::Ps::Capability do
  def build(data)
    described_class.send(:new, data)
  end

  def result(status = "full", reason = "Kept.", source: nil)
    { "status" => status, "reason" => reason, "source" => source }.compact
  end

  def both(target_result)
    { "svg" => target_result, "raster" => target_result }
  end

  def ledger(operators: { "fill" => both(result) },
             features: { "unknown_operator" => both(result("dropped")) })
    { "entries" => { "operators" => operators, "features" => features } }
  end

  describe ".default" do
    subject(:default) { described_class.default }

    let(:registered) do
      Eikogram::Ps::Model::Operators.load_all!
      Eikogram::Ps::Model::Operators.keywords
    end

    let(:vocabulary) { Eikogram::Ps::Model::Vocabulary.keywords }

    it "loads and validates the shipped ledger" do
      expect(default).to be_frozen
    end

    it "is deep-frozen and shareable across Ractors" do
      expect(Ractor.shareable?(default)).to be(true)
    end

    it "gives every vocabulary keyword svg and raster entries" do
      missing = vocabulary.reject do |keyword|
        default.lookup(keyword, :svg) && default.lookup(keyword, :raster)
      end

      expect(missing).to be_empty
    end

    it "lists every registered operator" do
      expect(registered - default.names(:operators)).to be_empty
    end

    %i[svg raster].each do |target|
      it "reports unhandled graphics and page operators for #{target}" do
        keywords = %w[
          currentcmykcolor currentdash currentgray currenthsbcolor
          currentlinecap currentlinejoin currentlinewidth currentmiterlimit
          currentrgbcolor sethalftone concatmatrix defaultmatrix identmatrix
          initmatrix invertmatrix currentpagedevice setpagedevice
        ]
        program = Eikogram::Ps.parse(keywords.join(" "))
        report = described_class::Report.call(program, target: target)

        expect(report.entries.map(&:keyword)).to match_array(keywords)
        expect(report.entries.map(&:reason))
          .to all(start_with("No visit handler"))
      end
    end

    it "lists only vocabulary keywords" do
      expect(default.names(:operators) - vocabulary).to be_empty
    end

    it "keeps << and >> as operators, not YAML merge keys" do
      expect(default.names(:operators)).to include("<<", ">>")
      expect(default.names(:operators)).not_to include("svg", "raster")
    end

    it "lists the unknown_operator feature the report falls back to" do
      expect(default.names(:features)).to include("unknown_operator")
    end

    it "keeps true and false as string keys" do
      expect(default.names(:operators)).to include("true", "false")
    end
  end

  describe ".lookup" do
    it "returns a status hash for an operator and target" do
      expect(described_class.lookup(:rectfill, :svg))
        .to match("status" => "dropped", "reason" => a_kind_of(String),
                  "source" => a_kind_of(String))
    end

    it "returns the result for an operator and target" do
      expect(described_class.lookup("eofill", :svg)).to include(
        "status" => "approximate",
        "source" => "lib/postsvg/visitors/ps_visitor/painting.rb",
      )
    end

    it "accepts string name, target and group" do
      expect(described_class.lookup("lineto", "raster", group: "operators"))
        .to include("status" => "full")
    end

    it "returns a feature result" do
      expect(described_class.lookup(:multiple_pages, :svg, group: :features))
        .to include("status" => "approximate")
    end

    it "returns nil for an unlisted name" do
      expect(described_class.lookup("zork", :svg)).to be_nil
    end

    it "returns nil for an unknown target" do
      expect(described_class.lookup("fill", :pdf)).to be_nil
    end

    it "raises for an unknown group" do
      expect { described_class.lookup("fill", :svg, group: :records) }
        .to raise_error(KeyError)
    end

    it "returns frozen results" do
      expect(described_class.lookup("fill", :svg)).to be_frozen
    end
  end

  describe "gem packaging" do
    it "includes the ledger" do
      path = File.expand_path("../../../eikogram-ps.gemspec", __dir__)

      expect(Gem::Specification.load(path).files)
        .to include("lib/eikogram/ps/capability/ledger.yml")
    end
  end

  describe "validation" do
    let(:partial_ledger) do
      <<~YAML
        entries:
          operators:
            fill:
              svg: {status: full, reason: Kept.}
              raster: {status: full, reason: Kept.}
          features:
            unknown_operator:
              svg: {status: dropped, reason: Dropped.}
              raster: {status: dropped, reason: Dropped.}
      YAML
    end

    it "accepts a minimal ledger" do
      expect(build(ledger).lookup("fill", :svg)).to eq(result)
    end

    it "rejects a ledger missing a vocabulary keyword" do
      expect { build(ledger).validate_vocabulary(%w[fill moveto lineto]) }
        .to raise_error(ArgumentError,
                        "operators: no svg and raster entries for " \
                        "moveto, lineto")
    end

    it "checks the vocabulary when loading a ledger file" do
      path = File.expand_path("../../../tmp/capability_partial.yml", __dir__)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, partial_ledger)

      expect { described_class.load(path) }
        .to raise_error(ArgumentError, /no svg and raster entries for .*moveto/)
    ensure
      FileUtils.rm_f(path)
    end

    it "rejects a ledger without entries" do
      expect { build({}) }.to raise_error(ArgumentError, /operators, features/)
    end

    it "rejects a missing group" do
      data = { "entries" => { "operators" => ledger["entries"]["operators"] } }

      expect do
        build(data)
      end.to raise_error(ArgumentError, /operators, features/)
    end

    it "rejects an empty group" do
      expect { build(ledger(features: {})) }
        .to raise_error(ArgumentError, "features: expected a nonempty mapping")
    end

    it "rejects a missing target" do
      expect { build(ledger(operators: { "fill" => { "svg" => result } })) }
        .to raise_error(ArgumentError,
                        "operators.fill: expected svg and raster targets")
    end

    it "rejects a non-string name" do
      expect do
        build(ledger(operators: { true => { "svg" => result,
                                            "raster" => result } }))
      end
        .to raise_error(ArgumentError,
                        "operators.true: expected svg and raster targets")
    end

    it "rejects an unknown status" do
      entry = { "svg" => result("lossy"), "raster" => result("lossy") }

      expect { build(ledger(operators: { "fill" => entry })) }
        .to raise_error(ArgumentError,
                        /operators.fill.svg: expected a valid status/)
    end

    it "rejects an empty reason" do
      entry = { "svg" => result("full", " "), "raster" => result }

      expect { build(ledger(operators: { "fill" => entry })) }
        .to raise_error(ArgumentError, /operators.fill.svg/)
    end

    it "rejects an unexpected result key" do
      entry = { "svg" => result.merge("note" => "x"), "raster" => result }

      expect { build(ledger(operators: { "fill" => entry })) }
        .to raise_error(ArgumentError, /operators.fill.svg/)
    end

    it "rejects a raster status better than SVG" do
      entry = { "svg" => result("dropped"), "raster" => result("full") }

      expect { build(ledger(operators: { "fill" => entry })) }
        .to raise_error(ArgumentError,
                        "operators.fill: raster cannot improve SVG status")
    end

    it "rejects a raster downgrade without a source" do
      entry = { "svg" => result("full"), "raster" => result("approximate") }

      expect { build(ledger(operators: { "fill" => entry })) }
        .to raise_error(ArgumentError,
                        "operators.fill: raster downgrade requires a source")
    end

    it "accepts a raster downgrade with a source" do
      raster = result("approximate", source: "evidence.md")
      entry = { "svg" => result("full"), "raster" => raster }

      capability = build(ledger(operators: { "fill" => entry }))

      expect(capability.lookup("fill", :raster)).to eq(raster)
    end

    it "reports invalid YAML as ArgumentError" do
      path = File.expand_path("../../../tmp/capability_invalid.yml", __dir__)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "entries: [unclosed")

      expect { described_class.load(path) }
        .to raise_error(ArgumentError, /invalid capability ledger/)
    ensure
      FileUtils.rm_f(path)
    end
  end

  describe Eikogram::Ps::Capability::Report do
    let(:source) do
      <<~PS
        /sq { 0 0 moveto 10 0 rlineto } def
        true { sq eofill } if
        sq fill zork zork
      PS
    end
    let(:program) { Eikogram::Ps.parse(source) }
    let(:report) { described_class.call(program, target: :svg) }

    it "lists each operator once with its count, status and source, sorted" do
      rows = report.entries.map { |e| [e.keyword, e.count, e.status] }

      expect(rows).to eq([
                           ["def", 1, "full"],
                           ["eofill", 1, "approximate"],
                           ["fill", 1, "full"],
                           ["if", 1, "full"],
                           ["moveto", 1, "full"],
                           ["rlineto", 1, "full"],
                           ["true", 1, "full"],
                           ["zork", 2, "dropped"],
                         ])
    end

    it "lists the program's lossy operators" do
      lossy = report.entries.reject { |e| e.status == "full" }

      expect(lossy.map { |e| [e.keyword, e.status] })
        .to eq([%w[eofill approximate], %w[zork dropped]])
    end

    it "takes a vocabulary keyword the model does not register from the " \
       "ledger" do
      entry = described_class.call(Eikogram::Ps.parse("0 0 1 1 arcto"),
                                   target: :svg)
        .entries.find { |e| e.keyword == "arcto" }

      expect(entry.to_h.slice(:status, :reason)).to eq(
        Eikogram::Ps::Capability.lookup(:arcto, :svg)
          .slice("status", "reason").transform_keys(&:to_sym),
      )
    end

    it "gives unknown operators the unknown_operator feature result" do
      zork = report.entries.find { |e| e.keyword == "zork" }

      feature = Eikogram::Ps::Capability
        .lookup(:unknown_operator, :svg, group: :features)

      expect(zork.to_h).to eq(
        feature.transform_keys(&:to_sym).merge(keyword: "zork", count: 2),
      )
    end

    def keywords_of(postscript)
      described_class.call(Eikogram::Ps.parse(postscript), target: :svg)
        .entries.map(&:keyword)
    end

    it "reports an operator after the last dictionary value" do
      expect(keywords_of("<< /A 1 frob >>")).to eq(["frob"])
    end

    it "does not count a user procedure call at top level or in a procedure" do
      expect(report.entries.map(&:keyword)).not_to include("sq")
    end

    it "does not count a call to a name bound to a non-procedure value" do
      expect(keywords_of("/w 10 def w 0 moveto")).to eq(%w[def moveto])
    end

    it "does not count a call to a procedure bound with bind def" do
      expect(keywords_of("/p { 0 0 moveto } bind def p p"))
        .to eq(%w[bind def moveto])
    end

    it "does not count a call to a key of a literal dictionary" do
      expect(keywords_of("<< /k { fill } >> begin k end"))
        .to eq(%w[begin end fill])
    end

    it "does not count a name bound with exch def, also inside a procedure" do
      expect(keywords_of("1 /x exch def x { 2 /h exch def h } exec"))
        .to eq(%w[def exch exec])
    end

    it "does not count a name bound to a value an unknown operator made" do
      expect(keywords_of("/pat1 1 makepattern def pat1"))
        .to eq(%w[def makepattern])
    end

    it "does not count a call to a name bound with store" do
      expect(keywords_of("/x 5 store x")).to eq(%w[store])
    end

    it "counts an operator a program only tests for with where" do
      source = "/setpagedevice where " \
               "{ pop << /PageSize [612 792] >> setpagedevice } if"
      report = described_class.call(Eikogram::Ps.parse(source),
                                    target: :svg)
      setpagedevice = report.entries.find { |e| e.keyword == "setpagedevice" }

      expect(report.entries.map(&:keyword))
        .to eq(%w[if pop setpagedevice where])
      expect([setpagedevice.count, setpagedevice.status]).to eq([1, "dropped"])
    end

    it "counts an unknown name that is only mentioned as a literal" do
      expect(keywords_of("/zork load pop zork")).to include("zork")
    end

    it "counts a bound keyword when the ledger lists it as an operator" do
      custom = Eikogram::Ps::Capability.send(
        :new, ledger(operators: { "zork" => both(result("approximate")) })
      )
      program = Eikogram::Ps.parse("/zork { } def zork { zork } pop")
      report = described_class.call(program, target: :svg, ledger: custom)
      zork = report.entries.find { |e| e.keyword == "zork" }

      expect([zork.count, zork.status]).to eq([1, "approximate"])
    end

    it "totals operator occurrences per status, in status order" do
      expect(report.totals).to eq(
        "dropped" => 2, "approximate" => 1, "full" => 6, "unknown" => 0,
      )
    end

    it "takes each entry from the requested target's column" do
      raster = result("dropped", "Rasterizer drops it.", source: "proof.md")
      custom = Eikogram::Ps::Capability.send(
        :new, ledger(operators: { "fill" => { "svg" => result,
                                              "raster" => raster } })
      )
      fill = lambda do |target|
        described_class.call(Eikogram::Ps.parse("fill"), target: target,
                                                         ledger: custom)
          .entries.first.status
      end

      expect([fill.call(:svg), fill.call(:raster)]).to eq(%w[full dropped])
    end

    it "rejects an unknown target" do
      expect { described_class.call(program, target: :pdf) }
        .to raise_error(ArgumentError, /unknown target "pdf"/)
    end

    it "marks a registered operator the ledger does not list as unknown" do
      custom = Eikogram::Ps::Capability.send(:new, ledger)
      unlisted = described_class.call(program, target: :svg, ledger: custom)
        .entries.find { |e| e.keyword == "moveto" }

      expect([unlisted.status, unlisted.reason])
        .to eq(["unknown", described_class::UNLISTED])
    end

    it "has a stable hash shape" do
      expect(report.to_h.keys).to eq(%i[target totals entries])
      expect(report.to_h[:entries].first.keys)
        .to eq(%i[keyword count status reason source])
    end

    it "is frozen" do
      expect([report, report.entries, report.totals, report.entries.first])
        .to all(be_frozen)
    end

    context "with a corpus fixture" do
      let(:source) { read_fixture("ps2svg/new_tests/03_clipping.ps") }

      it "lists statuses deterministically" do
        again = described_class.call(Eikogram::Ps.parse(source),
                                     target: :svg)

        expect(report.to_h).to eq(again.to_h)
      end

      it "sorts entries by keyword" do
        keywords = report.entries.map(&:keyword)

        expect(keywords).to eq(keywords.sort)
      end

      it "reports clip as approximate" do
        clip = report.entries.find { |e| e.keyword == "clip" }

        expect(clip.status).to eq("approximate")
      end

      it "has no unlisted operators" do
        expect(report.totals["unknown"]).to eq(0)
      end
    end
  end
end
