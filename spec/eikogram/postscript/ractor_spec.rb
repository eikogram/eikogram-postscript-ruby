# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"

# The context architecture. GLOBAL READ-ONLY content — the operator
# catalogue, the vocabulary table, the frozen data constants — is built once,
# deep-frozen with Ractor.make_shareable and shared with every Ractor.
# CONTEXT content — the native engine artifact, the tables a Ractor builds for
# itself — is per Ractor and never shared.
#
# A Ractor.new block cannot reference the example context, so the gem's
# constants are spelled out inside the blocks.
# rubocop:disable-next RSpec/DescribeClass
# Windows: in-process worker Ractors whose result the main Ractor waits on
# deadlock intermittently on Windows Ruby 4.0 -- whichever worker example runs
# first can hang the suite (the warm-up below fixed one ordering; the
# postsvg diagnostic runs showed the hang moving between worker examples).
# The group still runs on Linux and macOS; on Windows it is skipped.
RSpec.describe "Eikogram::Postscript context architecture",
               skip: Gem.win_platform? && "in-process Ractor deadlock on Windows Ruby 4.0" do
  let(:lib) { File.expand_path("../../../lib", __dir__) }

  # Ruby < 3.4 raises Ractor::UnsafeError when a worker Ractor autoloads a
  # constant, so the constants the worker blocks name are loaded in the main
  # Ractor first.
  # rubocop:disable-next RSpec/BeforeAfterAll
  before(:all) do
    Eikogram::Postscript::Capability.default
    Eikogram::Postscript::Model::Vocabulary.keywords
    # Warm the validate path too: its first call autoloads LensReport (and so
    # requires lens_core), and a worker Ractor must never be the first to
    # trigger that load.
    Eikogram::Postscript.validate("0 0 moveto")
  end

  # Ruby 3.4 calls the result of a Ractor block +take+; Ruby 4.0 renamed it
  # to +value+.
  def ractor_value(ractor)
    ractor.respond_to?(:value) ? ractor.value : ractor.take
  end

  # A child process, because this suite preloads the operator categories and
  # the vocabulary in its before(:suite).
  def run_child(script)
    stdout, _stderr, status = Open3.capture3(
      RbConfig.ruby, "-I", lib, "-reikogram/postscript", "-e", script
    )
    [stdout, status]
  end

  describe "context (CONTEXT state)" do
    it "gives the main Ractor and a worker Ractor different contexts" do
      worker = Ractor.new { Eikogram::Postscript.context.object_id }

      expect(ractor_value(worker))
        .not_to eq(Eikogram::Postscript.context.object_id)
    end

    it "starts with no native engine artifact" do
      expect(Eikogram::Postscript::Context.new.native_engine_artifact).to be_nil
    end

    it "answers main_ractor? for the main and a worker Ractor" do
      worker = Ractor.new { Eikogram::Postscript.main_ractor? }

      expect(Eikogram::Postscript.main_ractor?).to be(true)
      expect(ractor_value(worker)).to be(false)
    end
  end

  describe "operator catalogue (GLOBAL READ-ONLY)" do
    it "publishes a deep-frozen shareable catalogue" do
      catalogue = Eikogram::Postscript::Model::Operators.catalogue

      expect(catalogue).to be_frozen
      expect(catalogue).not_to be_empty
      expect(Ractor.shareable?(catalogue)).to be(true)
    end

    it "gives a worker Ractor the catalogue the main Ractor published" do
      worker = Ractor.new do
        [Eikogram::Postscript::Model::Operators.keywords,
         Eikogram::Postscript::Model::Operators["moveto"].name,
         Eikogram::Postscript::Model::Operators.registered?("no_such_operator")]
      end

      expect(ractor_value(worker)).to eq(
        [Eikogram::Postscript::Model::Operators.keywords,
         "Eikogram::Postscript::Model::Operators::Path::Moveto", false],
      )
    end

    it "parses, checks and serializes inside a worker Ractor" do
      worker = Ractor.new do
        program = Eikogram::Postscript.parse("0 0 moveto shfill")
        violations = Eikogram::Postscript.level_violations(program, level: 2)
        [program.body.last.class.name, violations.map(&:keyword),
         Eikogram::Postscript.serialize(program)]
      end

      result = ractor_value(worker)
      expect(result[0]).to eq(
        "Eikogram::Postscript::Model::Operators::Color::Shfill",
      )
      expect(result[1]).to eq(["shfill"])
      expect(result[2]).to include("moveto", "shfill")
    end

    it "parses in a worker Ractor the main Ractor never seeded" do
      stdout, status = run_child(<<~RUBY)
        worker = Ractor.new { Eikogram::Postscript.parse("1 2 add moveto") }
        program = worker.respond_to?(:value) ? worker.value : worker.take
        print program.body.last.class.name
      RUBY

      expect(status).to be_success
      expect(stdout).to eq("Eikogram::Postscript::Model::Operators::Path::Moveto")
    end

    it "reports a registration attempted from a worker Ractor" do
      worker = Ractor.new do
        klass = Class.new
        Eikogram::Postscript::Model::Operators.register("worker_only", klass)
        "registered"
      rescue Eikogram::Postscript::Error => e
        e.message
      end

      expect(ractor_value(worker)).to include("main Ractor")
      expect(Eikogram::Postscript::Model::Operators["worker_only"]).to be_nil
    end
  end

  describe "capability ledger (GLOBAL READ-ONLY)" do
    it "publishes the shipped ledger deep-frozen and shareable" do
      ledger = Eikogram::Postscript::Capability.default

      expect(ledger).to be_frozen
      expect(Ractor.shareable?(ledger)).to be(true)
      expect(Eikogram::Postscript::Capability::DEFAULT).to be(ledger)
      expect(Eikogram::Postscript::Capability.instance_variables).to be_empty
    end

    it "gives a worker Ractor the ledger the main Ractor published" do
      ledger = Eikogram::Postscript::Capability.default
      worker = Ractor.new do
        [Eikogram::Postscript::Capability.default.object_id,
         Eikogram::Postscript::Capability.lookup(:eofill, :svg),
         Eikogram::Postscript::Capability.default.names(:features)]
      end
      result = ractor_value(worker)

      expect(result[0]).to eq(ledger.object_id)
      expect(result[1]).to eq(ledger.lookup(:eofill, :svg))
      expect(result[2]).to eq(ledger.names(:features))
    end

    it "reports the capability of an operator the worker Ractor parsed" do
      worker = Ractor.new do
        program = Eikogram::Postscript.parse("0 0 moveto shfill")
        violations = Eikogram::Postscript.level_violations(program, level: 2)
        keyword = violations.first.keyword
        [violations.map(&:keyword),
         Eikogram::Postscript::Capability.lookup(keyword, :svg)]
      end
      result = ractor_value(worker)

      expect(result[0]).to eq(["shfill"])
      expect(result[1]).to eq(
        Eikogram::Postscript::Capability.lookup(:shfill, :svg),
      )
    end

    it "validates a program in a worker Ractor" do
      worker = Ractor.new do
        report = Eikogram::Postscript.validate("0 0 moveto shfill")
        [report.valid, report.diagnostics.map(&:code)]
      end
      result = ractor_value(worker)
      main = Eikogram::Postscript.validate("0 0 moveto shfill")

      expect(result[0]).to be(true)
      expect(result[1]).to eq(main.diagnostics.map(&:code))
    end
  end

  describe "vocabulary (GLOBAL READ-ONLY)" do
    it "shares one frozen keyword list with a worker Ractor" do
      keywords = Eikogram::Postscript::Model::Vocabulary.keywords
      worker = Ractor.new do
        Eikogram::Postscript::Model::Vocabulary.level("shfill")
      end

      expect(keywords).to be_frozen
      expect(Ractor.shareable?(keywords)).to be(true)
      expect(ractor_value(worker)).to eq(3)
    end

    it "lets a worker Ractor that arrives first build its own copy" do
      stdout, status = run_child(<<~RUBY)
        worker = Ractor.new do
          [Eikogram::Postscript::Model::Vocabulary.level("shfill"),
           Eikogram::Postscript::Model::Vocabulary.keywords.size]
        end
        result = worker.respond_to?(:value) ? worker.value : worker.take
        print result.join(",")
      RUBY
      keywords = Eikogram::Postscript::Model::Vocabulary.keywords.size

      expect(status).to be_success
      expect(stdout).to eq("3,#{keywords}")
    end
  end

  describe "frozen data constants (GLOBAL READ-ONLY)" do
    it "keeps every constant of the gem shareable" do
      unshareable = []
      seen = {}.compare_by_identity
      collect_constants(Eikogram::Postscript, unshareable, seen)

      expect(unshareable).to be_empty
    end

    def collect_constants(mod, found, seen)
      return unless mod.is_a?(Module) && !seen[mod]

      seen[mod] = true
      mod.constants(false).each do |name|
        collect_constant(mod, name, found, seen)
      end
    end

    def collect_constant(mod, name, found, seen)
      value = mod.const_get(name, false)
      return collect_constants(value, found, seen) if value.is_a?(Module)

      found << "#{mod}::#{name}" unless Ractor.shareable?(value)
    end
  end

  describe "native engine (CONTEXT)" do
    before do
      skip "parsanol native engine unavailable" unless
        Eikogram::Postscript::Source::NativeEngine.available?
    end

    it "is unavailable in a worker Ractor" do
      worker = Ractor.new do
        Eikogram::Postscript::Source::NativeEngine.available?
      end

      expect(ractor_value(worker)).to be(false)
    end

    it "explains an explicit engine: :native in a worker Ractor" do
      worker = Ractor.new do
        Eikogram::Postscript.tokenize("1 2 add", engine: :native)
        "tokenized"
      rescue Eikogram::Postscript::NativeEngineUnavailable => e
        e.message
      end

      expect(ractor_value(worker)).to include("main Ractor")
    end

    it "validates with the Ruby lexer for engine: :auto in a worker Ractor" do
      worker = Ractor.new { Eikogram::Postscript.validate("1 2 add").valid }

      expect(ractor_value(worker)).to be(true)
    end
  end
end
