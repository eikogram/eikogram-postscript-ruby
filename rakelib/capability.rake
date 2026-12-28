# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "yaml"

# Capability reports for the benchmark/corpus.yml PS->SVG corpus. postsvg's
# spec/fixtures corpus files are vendored here at the same paths; each is
# checked against its pinned SHA-256 before it is reported. A file that does
# not parse is listed with its error instead of a report.
module CapabilityCorpus
  ROOT = File.expand_path("..", __dir__)
  OUTPUTS = { "svg" => "ps2svg_corpus.json",
              "raster" => "raster_corpus.json" }.freeze

  module_function

  def write_reports
    directory = File.join(ROOT, "data/capability")
    FileUtils.mkdir_p(directory)
    OUTPUTS.each do |target, filename|
      File.binwrite(File.join(directory, filename), json(target))
    end
  end

  def json(target)
    "#{JSON.pretty_generate(sorted(report(target)))}\n"
  end

  def sorted(value)
    case value
    when Hash then value.sort.to_h.transform_values { |item| sorted(item) }
    when Array then value.map { |item| sorted(item) }
    else value
    end
  end

  def report(target)
    # Not YAML.safe_load_file: it needs Psych 3.3.2, and Ruby 3.0 ships
    # Psych 3.3.0.
    path = File.join(ROOT, "benchmark/corpus.yml")
    manifest = YAML.safe_load(File.read(path)) # rubocop:disable Style/YAMLFileRead
    files = manifest.fetch("files").sort_by { |entry| entry.fetch("path") }
      .map { |entry| file_report(entry, target) }
    {
      "corpus" => "#{manifest.fetch('repository')}@#{manifest.fetch('commit')}",
      "target" => target, "totals" => totals(files), "files" => files
    }
  end

  def file_report(entry, target)
    path = entry.fetch("path")
    program = Eikogram::Postscript.parse(source(path, entry.fetch("sha256")))
    report = Eikogram::Postscript::Capability::Report.call(program,
                                                           target: target)
    { "path" => path, "totals" => report.totals.dup,
      "entries" => report.entries.map { |e| e.to_h.transform_keys(&:to_s) } }
  rescue Eikogram::Postscript::ParseError => e
    { "path" => path, "error" => "#{e.class}: #{e.message}" }
  end

  def source(path, sha256)
    source = File.binread(File.join(ROOT, path))
    return source if Digest::SHA256.hexdigest(source) == sha256

    abort("capability:corpus: #{path}: SHA-256 mismatch with " \
          "benchmark/corpus.yml")
  end

  def totals(files)
    totals = Eikogram::Postscript::Capability::Report::STATUSES.to_h { |s| [s, 0] }
    files.each do |file|
      file.fetch("totals", {}).each { |status, count| totals[status] += count }
    end
    totals
  end
end

namespace :capability do
  desc "Write both corpus JSON reports or print YAML for svg or raster"
  task :corpus, [:target] do |_task, args|
    $LOAD_PATH.unshift(File.join(CapabilityCorpus::ROOT, "lib"))
    require "eikogram/postscript"

    if args[:target]
      puts YAML.dump(CapabilityCorpus.report(args[:target]))
    else
      CapabilityCorpus.write_reports
    end
  end
end
