# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "../../script/release_check"

RSpec.describe ReleaseCheck do
  let(:tmpdir) { Dir.mktmpdir }
  let(:coverage_path) { File.join(tmpdir, "coverage.yml") }
  let(:doc_path) { File.join(tmpdir, "operators.adoc") }

  after { FileUtils.remove_entry(tmpdir) }

  def write_current
    File.write(coverage_path, OperatorInventory.render_coverage(coverage_path))
    File.write(doc_path, OperatorInventory.render)
  end

  it "reports no violations for the committed artifacts" do
    expect(described_class.violations).to eq([])
  end

  it "reports missing artifacts" do
    violations = described_class.violations(coverage_path: coverage_path,
                                            doc_path: doc_path)

    expect(violations.size).to eq(2)
    expect(violations).to all(include("release:prepare"))
  end

  it "reports a stale coverage entry for the current version" do
    write_current
    version = Eikogram::Postscript::VERSION
    stale = File.read(coverage_path)
      .sub(/^#{Regexp.escape(version)}:/, "0.0.0:")
    File.write(coverage_path, stale)

    expect(described_class.violations(coverage_path: coverage_path,
                                      doc_path: doc_path))
      .to include(a_string_matching(%r{\Adata/coverage\.yml}))
  end

  it "reports a stale operator doc" do
    write_current
    File.write(doc_path, "#{File.read(doc_path)}stale\n")

    expect(described_class.violations(coverage_path: coverage_path,
                                      doc_path: doc_path))
      .to include(a_string_matching(%r{\Adocs/operators\.adoc}))
  end
end
