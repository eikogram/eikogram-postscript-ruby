# frozen_string_literal: true

require "spec_helper"
require "digest"
require "fileutils"

# Pins the serializer's output bytes: the SHA-256 of each fixture's canonical
# form is compared with a golden file under spec/fixtures/canonical/.
# Regenerate after an intended format change with:
#   UPDATE_CANONICAL=1 bundle exec rspec <this file>
# rubocop:disable RSpec/DescribeClass, RSpec/LeakyLocalVariable
RSpec.describe "PostScript canonical bytes" do
  # rubocop:enable RSpec/DescribeClass
  fixtures_dir = File.expand_path("../../fixtures", __dir__)
  golden_dir = File.join(fixtures_dir, "canonical")
  update = ENV["UPDATE_CANONICAL"] == "1"

  def canonical(path)
    program = Eikogram::Postscript.parse(File.binread(path))
    Eikogram::Postscript.serialize(program, creator: "Canonical")
  end

  def with_encodings(external, internal)
    saved = [Encoding.default_external, Encoding.default_internal]
    verbose = $VERBOSE
    $VERBOSE = nil
    Encoding.default_external = external
    Encoding.default_internal = internal
    yield
  ensure
    Encoding.default_external, Encoding.default_internal = saved
    $VERBOSE = verbose
  end

  paths = Dir[File.join(fixtures_dir, "{fonts,eps2svg}", "*.{ps,eps}")]

  it "finds fixtures" do
    expect(paths).not_to be_empty
  end

  paths.each do |path|
    name = path.delete_prefix("#{fixtures_dir}/")
    golden = File.join(golden_dir, "#{name.tr('/', '_')}.sha256")

    describe name do
      it "matches the golden SHA-256" do
        digest = Digest::SHA256.hexdigest(canonical(path))
        if update
          FileUtils.mkdir_p(golden_dir)
          File.write(golden, "#{digest}\n")
        end
        expect(File.exist?(golden)).to be(true), "missing #{golden}"
        expect(digest).to eq(File.read(golden).strip)
      end

      it "round-trips the golden bytes without overriding the parsed creator" do
        reparsed = Eikogram::Postscript.parse(canonical(path))
        bytes = Eikogram::Postscript.serialize(reparsed)
        expect(Digest::SHA256.hexdigest(bytes)).to eq(File.read(golden).strip)
      end

      it "serializes twice to identical bytes" do
        first = canonical(path)
        expect(canonical(path)).to eq(first)
      end

      it "is identical with default_external/internal switched" do
        baseline = canonical(path)
        [[Encoding::ISO_8859_1, nil], [Encoding::UTF_16LE, Encoding::UTF_8],
         [Encoding::US_ASCII, Encoding::UTF_8]].each do |external, internal|
          with_encodings(external, internal) do
            expect(canonical(path).b).to eq(baseline.b)
          end
        end
      end
    end
  end
end
# rubocop:enable RSpec/LeakyLocalVariable
