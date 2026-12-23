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
RSpec.describe "Eikogram::Postscript context architecture" do
  let(:lib) { File.expand_path("../../../lib", __dir__) }

  def run_child(script)
    stdout, _stderr, status = Open3.capture3(
      RbConfig.ruby, "-I", lib, "-reikogram/postscript", "-e", script
    )
    [stdout, status]
  end

  describe "context (CONTEXT state)" do
    it "gives the main Ractor and a worker Ractor different contexts" do
      worker_id = Ractor.new do
        Eikogram::Postscript.context.object_id
      end.value

      expect(worker_id).not_to eq(Eikogram::Postscript.context.object_id)
    end

    it "starts with no native engine artifact" do
      expect(Eikogram::Postscript::Context.new.native_engine_artifact).to be_nil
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
      end.value

      expect(worker).to eq(
        [Eikogram::Postscript::Model::Operators.keywords,
         "Eikogram::Postscript::Model::Operators::Path::Moveto", false],
      )
    end

    it "parses, checks and serializes inside a worker Ractor" do
      result = Ractor.new do
        program = Eikogram::Postscript.parse("0 0 moveto shfill")
        violations = Eikogram::Postscript.level_violations(program, level: 2)
        [program.body.last.class.name, violations.map(&:keyword),
         Eikogram::Postscript.serialize(program)]
      end.value

      expect(result[0]).to eq(
        "Eikogram::Postscript::Model::Operators::Color::Shfill",
      )
      expect(result[1]).to eq(["shfill"])
      expect(result[2]).to include("moveto", "shfill")
    end

    it "parses in a worker Ractor the main Ractor never seeded" do
      stdout, status = run_child(<<~RUBY)
        program = Ractor.new do
          Eikogram::Postscript.parse("1 2 add moveto")
        end.value
        print program.body.last.class.name
      RUBY

      expect(status).to be_success
      expect(stdout).to eq("Eikogram::Postscript::Model::Operators::Path::Moveto")
    end

    it "reports a registration attempted from a worker Ractor" do
      message = Ractor.new do
        klass = Class.new
        Eikogram::Postscript::Model::Operators.register("worker_only", klass)
        "registered"
      rescue Eikogram::Postscript::Error => e
        e.message
      end.value

      expect(message).to include("main Ractor")
      expect(Eikogram::Postscript::Model::Operators["worker_only"]).to be_nil
    end
  end

  describe "vocabulary (GLOBAL READ-ONLY)" do
    it "shares one frozen keyword list with a worker Ractor" do
      keywords = Eikogram::Postscript::Model::Vocabulary.keywords
      level = Ractor.new do
        Eikogram::Postscript::Model::Vocabulary.level("shfill")
      end.value

      expect(keywords).to be_frozen
      expect(Ractor.shareable?(keywords)).to be(true)
      expect(level).to eq(3)
    end

    it "lets a worker Ractor that arrives first build its own copy" do
      stdout, status = run_child(<<~RUBY)
        result = Ractor.new do
          [Eikogram::Postscript::Model::Vocabulary.level("shfill"),
           Eikogram::Postscript::Model::Vocabulary.keywords.size]
        end.value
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
      expect(Ractor.new do
        Eikogram::Postscript::Source::NativeEngine.available?
      end.value).to be(false)
    end

    it "explains an explicit engine: :native in a worker Ractor" do
      message = Ractor.new do
        Eikogram::Postscript.tokenize("1 2 add", engine: :native)
        "tokenized"
      rescue Eikogram::Postscript::NativeEngineUnavailable => e
        e.message
      end.value

      expect(message).to include("main Ractor")
    end

    it "validates with the Ruby lexer for engine: :auto in a worker Ractor" do
      expect(Ractor.new do
        Eikogram::Postscript.validate("1 2 add").valid
      end.value).to be(true)
    end
  end
end
