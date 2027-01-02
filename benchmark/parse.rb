#!/usr/bin/env ruby
# frozen_string_literal: true

# Times Eikogram::Ps.parse on the fixture corpus with one engine.
#
#   bundle exec ruby benchmark/parse.rb [--corpus] [--summary PATH]
#   bundle exec ruby benchmark/parse.rb --engine native [--corpus]
#   bundle exec ruby benchmark/check_budgets.rb tmp/summary.json
#
# Summary v1 records engine, runtime and inputs keyed by display name.
# Time and allocations are per warmed parse. Peak RSS covers the entire
# worker including warm-up (Linux VmHWM or sampled ps, in KiB).
#
# Inputs are the fixtures that parse, plus ps2svg/img.ps repeated to
# about 250 KB and 1 MB. A requested native run fails if parsanol's
# native engine is unavailable.

require_relative "measure"
require "digest"
require "fileutils"
require "net/http"
require "optparse"
require "tmpdir"
require "yaml"
require_relative "../lib/eikogram/ps"

def download_corpus_file(base_url, path, cache)
  response = Net::HTTP.get_response(URI("#{base_url}/#{path}"))
  unless response.is_a?(Net::HTTPSuccess)
    abort("corpus: #{path}: HTTP #{response.code} #{response.message}")
  end

  FileUtils.mkdir_p(File.dirname(cache))
  File.binwrite(cache, response.body)
end

def read_corpus_file(entry, commit, base_url)
  path = entry.fetch("path")
  cache = File.join(Dir.tmpdir, "postscript-corpus", commit, path)
  download_corpus_file(base_url, path, cache) unless File.exist?(cache)
  source = File.binread(cache)
  expected = entry.fetch("sha256")
  actual = Digest::SHA256.hexdigest(source)
  unless actual == expected
    abort("corpus: #{path}: SHA-256 mismatch: " \
          "expected #{expected}, actual #{actual}")
  end
  source
end

def corpus_inputs
  manifest = YAML.safe_load_file(File.join(__dir__, "corpus.yml"))
  repository = manifest.fetch("repository")
  commit = manifest.fetch("commit")
  files = manifest.fetch("files")
  puts "corpus: #{repository}@#{commit}, #{files.length} files"
  base_url = "https://raw.githubusercontent.com/#{repository}/#{commit}"
  files.to_h do |entry|
    [entry.fetch("path"), read_corpus_file(entry, commit, base_url)]
  end
end

engine = :ruby
corpus = false
summary = File.expand_path("../tmp/summary.json", __dir__)
OptionParser.new do |opts|
  opts.on("--summary PATH", "JSON output (default tmp/summary.json)") do |path|
    summary = path
  end
  opts.on("--corpus", "Use the pinned corpus manifest") { corpus = true }
  opts.on("--engine ENGINE", %w[ruby native], "ruby (default) or native") do |e|
    engine = e.to_sym
  end
end.parse!

if corpus
  inputs = corpus_inputs
else
  fixtures = File.expand_path("../spec/fixtures", __dir__)
  img = File.read(File.join(fixtures, "ps2svg/img.ps"))
  inputs = Dir[File.join(fixtures, "**/*.{ps,eps}")].to_h do |path|
    [path.delete_prefix("#{fixtures}/"), File.read(path)]
  end
  inputs["img.ps x8"] = ([img] * 8).join("\n")
  inputs["img.ps x30"] = ([img] * 30).join("\n")
end

if engine == :native
  Eikogram::Ps::Source::NativeEngine.available? ||
    abort("engine: native is unavailable (needs parsanol >= " \
          "#{Eikogram::Ps::Source::NativeEngine::MINIMUM_VERSION})")
  puts "engine: native, parsanol #{Parsanol::VERSION}"
else
  puts "engine: ruby"
end
puts "ruby #{RUBY_VERSION}, #{RUBY_PLATFORM}"

results = {}
total = 0.0
inputs.each do |name, source|
  metrics = ParseBenchmark.measure(source, engine)
  results[name] = metrics.merge("bytes" => source.bytesize)
  if metrics["error"]
    printf("  %-44s %9d B  fails: %s\n", name, source.bytesize,
           metrics["error"])
    next
  end

  total += metrics.fetch("time_ms")
  printf("  %-44s %9d B %10.1f ms %8d KiB %10d objects\n",
         name, source.bytesize, metrics.fetch("time_ms"),
         metrics.fetch("peak_rss_kb"), metrics.fetch("allocated_objects"))
end
failed = results.count { |_, metrics| metrics["error"] }
printf("%d parsed, %d failed (expected: invalid input), %.1f ms in all\n",
       results.size - failed, failed, total)
report = { schema_version: 1, engine: engine, ruby_version: RUBY_VERSION,
           platform: RUBY_PLATFORM, corpus: corpus ? "postsvg" : "fixtures",
           inputs: results }
FileUtils.mkdir_p(File.dirname(summary))
File.write(summary, JSON.pretty_generate(report) << "\n")
